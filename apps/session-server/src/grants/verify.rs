use super::{Admission, Claims};
use crate::{Failure, access::Credential, now, rooms::RoomId};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use jsonwebtoken::{Algorithm, DecodingKey, Validation, decode};
use serde::Deserialize;
use serde_json::json;
use sha2::{Digest, Sha256};
use uuid::Uuid;

#[derive(Clone)]
pub struct Verifier {
    pub(super) origin: String,
    pub audience: String,
    pub(super) verifying: DecodingKey,
    pub(super) kid: String,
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

impl Verifier {
    pub fn verify(
        &self,
        token: &str,
        proof: &str,
        nonce: &str,
        request: Uuid,
        credentials: &[Credential],
    ) -> Result<(RoomId, Admission), Failure> {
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
            RoomId {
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
