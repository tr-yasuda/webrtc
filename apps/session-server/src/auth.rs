use crate::{
    Credential, now,
    session::{Admission, Failure, Permissions},
    store::Target,
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use jsonwebtoken::{Algorithm, DecodingKey, EncodingKey, Header, Validation, decode, encode};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use uuid::Uuid;

#[derive(Deserialize, Serialize)]
#[serde(deny_unknown_fields)]
struct PublicKey {
    crv: String,
    kty: String,
    x: String,
    y: String,
}
impl PublicKey {
    fn verifier(&self) -> Result<DecodingKey, Failure> {
        let invalid = Failure("BAD_REQUEST");
        if self.crv != "P-256"
            || self.kty != "EC"
            || [&self.x, &self.y]
                .iter()
                .any(|v| !B64.decode(v).is_ok_and(|b| b.len() == 32))
        {
            return Err(invalid);
        }
        DecodingKey::from_ec_components(&self.x, &self.y).map_err(|_| invalid)
    }
}
#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct GrantRequest {
    purpose: String,
    subject: String,
    permissions: Permissions,
    public_key: PublicKey,
}
#[derive(Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
struct Confirmation {
    jwk: PublicKey,
}
#[derive(Serialize, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct Claims {
    iss: String,
    aud: String,
    sub: String,
    tenant_id: Uuid,
    room_id: Uuid,
    credential_id: Uuid,
    purpose: String,
    permissions: Permissions,
    iat: u64,
    nbf: u64,
    exp: u64,
    jti: String,
    cnf: Confirmation,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Proof {
    aud: String,
    nonce: String,
    jti: String,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Protected {
    alg: String,
    typ: String,
    #[serde(default)]
    kid: Option<String>,
}
fn valid_header(token: &str, typ: &str, kid: Option<&str>) -> bool {
    let Some((part, _)) = token.split_once('.') else {
        return false;
    };
    let Ok(data) = B64.decode(part) else {
        return false;
    };
    let Ok(header) = serde_json::from_slice::<Protected>(&data) else {
        return false;
    };
    header.alg == "ES256" && header.typ == typ && header.kid.as_deref() == kid
}
pub struct Issuer {
    pub origin: String,
    pub audience: String,
    pub signal_url: String,
    pub signing: EncodingKey,
    pub verifying: DecodingKey,
    pub kid: String,
}
impl Issuer {
    pub fn issue(&self, c: &Credential, room: Uuid, r: GrantRequest) -> Result<Value, Failure> {
        if r.purpose != "join" || r.subject.is_empty() || r.subject.chars().count() > 128 {
            return Err(Failure("BAD_REQUEST"));
        }
        r.public_key.verifier()?;
        let iat = now() / 1000;
        let claims = Claims {
            iss: self.origin.clone(),
            aud: self.audience.clone(),
            sub: r.subject,
            tenant_id: c.tenant,
            room_id: room,
            credential_id: c.id,
            purpose: r.purpose,
            permissions: r.permissions,
            iat,
            nbf: iat - 1,
            exp: iat + 60,
            jti: B64.encode(rand::random::<[u8; 16]>()),
            cnf: Confirmation { jwk: r.public_key },
        };
        let mut h = Header::new(Algorithm::ES256);
        h.typ = Some("sfu-grant+jwt".into());
        h.kid = Some(self.kid.clone());
        let token =
            encode(&h, &claims, &self.signing).map_err(|_| Failure("INTERNAL_UNAVAILABLE"))?;
        Ok(json!({"token":token,"expiresAt":claims.exp,"signalUrl":self.signal_url}))
    }

    pub fn verify(
        &self,
        token: &str,
        proof: &str,
        nonce: &str,
        request: Uuid,
        credentials: &[Credential],
    ) -> Result<(Target, Admission), Failure> {
        let invalid = Failure("GRANT_INVALID");
        let bad_proof = Failure("PROOF_INVALID");
        if !valid_header(token, "sfu-grant+jwt", Some(&self.kid)) {
            return Err(invalid);
        }
        let mut rules = Validation::new(Algorithm::ES256);
        rules.set_audience(&[&self.audience]);
        rules.set_issuer(&[&self.origin]);
        rules.leeway = 0;
        rules.validate_nbf = true;
        let c = decode::<Claims>(token, &self.verifying, &rules)
            .map_err(|e| match e.kind() {
                jsonwebtoken::errors::ErrorKind::ExpiredSignature => Failure("GRANT_EXPIRED"),
                _ => invalid,
            })?
            .claims;
        let time = now() / 1000;
        if c.purpose != "join"
            || c.iat > time + 1
            || c.nbf + 1 != c.iat
            || c.exp != c.iat + 60
            || time >= c.exp
        {
            return Err(invalid);
        }
        if !credentials
            .iter()
            .any(|k| k.id == c.credential_id && k.tenant == c.tenant_id)
        {
            return Err(Failure("GRANT_REVOKED"));
        }
        if !valid_header(proof, "sfu-proof+jwt", None) {
            return Err(bad_proof);
        }
        let mut rules = Validation::new(Algorithm::ES256);
        rules.required_spec_claims.clear();
        rules.validate_exp = false;
        rules.set_audience(&[&self.audience]);
        let p = decode::<Proof>(proof, &c.cnf.jwk.verifier()?, &rules)
            .map_err(|_| bad_proof)?
            .claims;
        if p.aud != self.audience || p.nonce != nonce || p.jti != c.jti {
            return Err(bad_proof);
        }
        let thumb = B64.encode(Sha256::digest(
            serde_json::to_vec(&c.cnf.jwk).map_err(|_| invalid)?,
        ));
        let key = B64.encode(Sha256::digest(json!([c.sub, thumb, request]).to_string()));
        Ok((
            Target {
                tenant: c.tenant_id,
                room: c.room_id,
            },
            Admission {
                key,
                jti: c.jti,
                permissions: c.permissions,
            },
        ))
    }
}
