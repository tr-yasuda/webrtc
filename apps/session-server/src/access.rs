use crate::{Failure, now};
use axum::http::{HeaderMap, header};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde::Deserialize;
use sha2::{Digest, Sha256};
use std::sync::Arc;
use subtle::ConstantTimeEq;
use uuid::Uuid;

pub type Credentials = Arc<Vec<Credential>>;

#[derive(Deserialize)]
pub struct Credential {
    pub id: Uuid,
    pub tenant: Uuid,
    digest: String,
    expires: u64,
    operations: Vec<String>,
}

pub fn authenticate<'a>(
    credentials: &'a [Credential],
    headers: &HeaderMap,
) -> Result<&'a Credential, Failure> {
    let invalid = Failure("UNAUTHENTICATED");
    let (id, secret) = headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .and_then(|v| v.split_once('.'))
        .ok_or(invalid)?;
    let credential = credentials
        .iter()
        .find(|credential| credential.id.to_string() == id)
        .ok_or(invalid)?;
    let bytes = B64.decode(secret).map_err(|_| invalid)?;
    let digest = format!("{:x}", Sha256::digest(&bytes));
    if bytes.len() != 32
        || !bool::from(credential.digest.as_bytes().ct_eq(digest.as_bytes()))
        || credential.expires <= now() / 1000
    {
        return Err(invalid);
    }
    Ok(credential)
}

impl Credential {
    pub fn allow(&self, op: &str) -> Result<(), Failure> {
        if !self.operations.iter().any(|s| s == op) {
            return Err(Failure("FORBIDDEN"));
        }
        Ok(())
    }
}
