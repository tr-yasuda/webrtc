use crate::{Credential, Failure, Service, auth::GrantRequest, now, store::Target};
use axum::{
    Json,
    extract::{Path, State},
    http::{HeaderMap, StatusCode, header},
    response::IntoResponse,
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde::Deserialize;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use uuid::Uuid;

fn credential<'a>(app: &'a Service, h: &HeaderMap) -> Result<&'a Credential, Failure> {
    let invalid = Failure("UNAUTHENTICATED");
    let (id, secret) = h
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .and_then(|v| v.split_once('.'))
        .ok_or(invalid)?;
    let c = app
        .credentials
        .iter()
        .find(|c| c.id.to_string() == id)
        .ok_or(invalid)?;
    let bytes = B64.decode(secret).map_err(|_| invalid)?;
    let digest = format!("{:x}", Sha256::digest(&bytes));
    if bytes.len() != 32
        || !bool::from(c.digest.as_bytes().ct_eq(digest.as_bytes()))
        || c.expires <= now() / 1000
    {
        return Err(invalid);
    }
    Ok(c)
}
impl Credential {
    fn allow(&self, op: &str) -> Result<(), Failure> {
        if !self.operations.iter().any(|s| s == op) {
            return Err(Failure("FORBIDDEN"));
        }
        Ok(())
    }
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Empty {}
pub async fn create(
    State(app): State<Service>,
    h: HeaderMap,
    Json(_): Json<Empty>,
) -> Result<impl IntoResponse, Failure> {
    let c = credential(&app, &h)?;
    c.allow("create")?;
    let key = h
        .get("idempotency-key")
        .and_then(|s| s.to_str().ok())
        .and_then(crate::id)
        .ok_or(Failure("BAD_REQUEST"))?;
    let room = app.store.create(c.tenant, key).await?;
    Ok((
        StatusCode::CREATED,
        Json(json!({"tenantId":c.tenant,"roomId":room})),
    ))
}
pub async fn grant(
    State(app): State<Service>,
    h: HeaderMap,
    Path(room): Path<Uuid>,
    Json(req): Json<GrantRequest>,
) -> Result<impl IntoResponse, Failure> {
    let c = credential(&app, &h)?;
    app.store
        .read(
            Target {
                tenant: c.tenant,
                room,
            },
            None,
        )
        .await?;
    c.allow("grant")?;
    let grant = app.issuer.issue(c, room, req)?;
    Ok((
        StatusCode::CREATED,
        [(header::CACHE_CONTROL, "no-store")],
        Json(grant),
    ))
}
pub async fn member(
    State(app): State<Service>,
    h: HeaderMap,
    Path((room, id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Value>, Failure> {
    let c = credential(&app, &h)?;
    let state = app
        .store
        .read(
            Target {
                tenant: c.tenant,
                room,
            },
            None,
        )
        .await?;
    let member = state.members.get(&id).ok_or(Failure("NOT_FOUND"))?;
    c.allow("read")?;
    Ok(Json(member.status(id)))
}
