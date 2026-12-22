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
        .and_then(|v| v.split_once(' '))
        .filter(|(scheme, _)| scheme.eq_ignore_ascii_case("Bearer"))
        .map(|(_, token)| token.trim_start_matches(' '))
        .and_then(|v| v.split_once('.'))
        .ok_or(invalid)?;
    let credential = credentials
        .iter()
        .find(|credential| credential.id.to_string() == id)
        .ok_or(invalid)?;
    let bytes = B64.decode(secret).map_err(|_| invalid)?;
    let digest = format!("{:x}", Sha256::digest(&bytes));
    if bytes.len() != 32 || !bool::from(credential.digest.as_bytes().ct_eq(digest.as_bytes())) {
        return Err(invalid);
    }
    credential.require_valid_at(now() / 1000)?;
    Ok(credential)
}

impl Credential {
    pub fn require_valid_at(&self, seconds: u64) -> Result<(), Failure> {
        if seconds >= self.expires {
            return Err(Failure("UNAUTHENTICATED"));
        }
        Ok(())
    }

    pub fn allow(&self, op: &str) -> Result<(), Failure> {
        self.require_valid_at(now() / 1000)?;
        if !self.operations.iter().any(|s| s == op) {
            return Err(Failure("FORBIDDEN"));
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn grant_permission_ends_at_credential_expiry() {
        let credential = Credential {
            id: Uuid::new_v4(),
            tenant: Uuid::new_v4(),
            expires: now() / 1000,
            digest: String::new(),
            operations: vec!["grant".into()],
        };
        credential.require_valid_at(credential.expires - 1).unwrap();
        assert!(matches!(
            credential.allow("grant"),
            Err(Failure("UNAUTHENTICATED"))
        ));
    }

    #[test]
    fn authentication_and_operation_permission_are_separate() {
        let bytes = rand::random::<[u8; 32]>();
        let credential = Credential {
            id: Uuid::new_v4(),
            tenant: Uuid::new_v4(),
            expires: now() / 1000 + 60,
            digest: format!("{:x}", Sha256::digest(bytes)),
            operations: vec!["read".into()],
        };
        let mut credentials = [credential];
        let mut headers = HeaderMap::new();
        let bearer = format!("bEaReR  {}.{}", credentials[0].id, B64.encode(bytes));
        headers.insert(header::AUTHORIZATION, bearer.parse().unwrap());
        let authenticated = authenticate(&credentials, &headers).unwrap();
        authenticated.allow("read").unwrap();
        assert!(matches!(
            authenticated.allow("grant"),
            Err(Failure("FORBIDDEN"))
        ));
        credentials[0].expires = now() / 1000;
        assert!(matches!(
            authenticate(&credentials, &headers),
            Err(Failure("UNAUTHENTICATED"))
        ));
    }
}
