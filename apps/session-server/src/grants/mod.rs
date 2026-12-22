mod issue;
mod verify;
pub use issue::{Signer, routes};
pub use verify::Verifier;

use crate::Failure;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use jsonwebtoken::DecodingKey;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use uuid::Uuid;

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Permissions {
    pub publish: bool,
    pub subscribe: bool,
}

pub struct Admission {
    pub expires_at: u64,
    pub key: String,
    pub jti: String,
    pub permissions: Permissions,
}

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

pub fn keys(
    origin: String,
    audience: String,
    signal_url: String,
    signing: &str,
    verification: &str,
) -> Result<(Signer, Verifier), jsonwebtoken::errors::Error> {
    let kid = B64.encode(Sha256::digest(verification.as_bytes()));
    let signer = Signer {
        origin: origin.clone(),
        audience: audience.clone(),
        signal_url,
        signing: jsonwebtoken::EncodingKey::from_ec_pem(signing.as_bytes())?,
        kid: kid.clone(),
    };
    let verifier = Verifier {
        origin,
        audience,
        verifying: DecodingKey::from_ec_pem(verification.as_bytes())?,
        kid,
    };
    Ok((signer, verifier))
}
