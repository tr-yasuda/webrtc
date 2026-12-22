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
        let claims = decode::<Claims>(token, &self.verifying, &rules)
            .map_err(|e| match e.kind() {
                jsonwebtoken::errors::ErrorKind::ExpiredSignature => Failure("GRANT_EXPIRED"),
                _ => invalid,
            })?
            .claims;
        if claims.purpose != "join" {
            return Err(invalid);
        }
        check_lifetime(claims.iat, claims.nbf, claims.exp, now() / 1000)?;
        if !credentials.iter().any(|credential| {
            credential.id == claims.credential_id && credential.tenant == claims.tenant_id
        }) {
            return Err(Failure("GRANT_REVOKED"));
        }
        if !valid_header(proof, "sfu-proof+jwt", None) {
            return Err(bad_proof);
        }
        let mut rules = Validation::new(Algorithm::ES256);
        rules.required_spec_claims.clear();
        rules.validate_exp = false;
        rules.set_audience(&[&self.audience]);
        let presentation = decode::<Proof>(proof, &claims.cnf.jwk.verifier()?, &rules)
            .map_err(|_| bad_proof)?
            .claims;
        if presentation.aud != self.audience
            || presentation.nonce != nonce
            || presentation.jti != claims.jti
        {
            return Err(bad_proof);
        }
        let thumb = B64.encode(Sha256::digest(
            serde_json::to_vec(&claims.cnf.jwk).map_err(|_| invalid)?,
        ));
        let key = B64.encode(Sha256::digest(
            json!([claims.sub, thumb, request]).to_string(),
        ));
        Ok((
            RoomId {
                tenant: claims.tenant_id,
                room: claims.room_id,
            },
            Admission {
                expires_at: claims.exp,
                key,
                jti: claims.jti,
                permissions: claims.permissions,
            },
        ))
    }
}

fn check_lifetime(iat: u64, nbf: u64, exp: u64, time: u64) -> Result<(), Failure> {
    if iat > time.saturating_add(1)
        || nbf.checked_add(1) != Some(iat)
        || iat.checked_add(60) != Some(exp)
    {
        return Err(Failure("GRANT_INVALID"));
    }
    if time >= exp {
        return Err(Failure("GRANT_EXPIRED"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expiry_is_exclusive_and_tells_the_client_to_refresh() {
        check_lifetime(100, 99, 160, 159).unwrap();
        for time in [160, 161] {
            assert!(matches!(
                check_lifetime(100, 99, 160, time),
                Err(Failure("GRANT_EXPIRED"))
            ));
        }
        assert!(matches!(
            check_lifetime(100, 99, 161, 159),
            Err(Failure("GRANT_INVALID"))
        ));
    }
}
