use super::{Claims, Confirmation, Permissions, PublicKey};
use crate::{
    Failure,
    access::{Credential, Credentials, credential},
    now,
    rooms::{RoomId, Rooms},
};
use axum::{
    Json, Router,
    extract::{Path, State},
    http::{HeaderMap, StatusCode, header},
    response::IntoResponse,
    routing::post,
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use jsonwebtoken::{Algorithm, EncodingKey, Header, encode};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

#[derive(Clone)]
pub struct Signer {
    pub(super) origin: String,
    pub(super) audience: String,
    pub(super) signal_url: String,
    pub(super) signing: EncodingKey,
    pub(super) kid: String,
}

#[derive(Clone)]
struct Grants {
    credentials: Credentials,
    rooms: Rooms,
    signer: Signer,
}

pub fn routes(credentials: Credentials, rooms: Rooms, signer: Signer) -> Router {
    Router::new()
        .route("/v1/rooms/{room}/grants", post(grant))
        .with_state(Grants {
            credentials,
            rooms,
            signer,
        })
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
struct GrantRequest {
    purpose: String,
    subject: String,
    permissions: Permissions,
    public_key: PublicKey,
}

async fn grant(
    State(app): State<Grants>,
    h: HeaderMap,
    Path(room): Path<Uuid>,
    Json(req): Json<GrantRequest>,
) -> Result<impl IntoResponse, Failure> {
    let c = credential(&app.credentials, &h)?;

    app.rooms
        .require(RoomId {
            tenant: c.tenant,
            room,
        })
        .await?;
    c.allow("grant")?;
    let grant = app.signer.issue(c, room, req)?;
    Ok((
        StatusCode::CREATED,
        [(header::CACHE_CONTROL, "no-store")],
        Json(grant),
    ))
}

impl Signer {
    fn issue(&self, c: &Credential, room: Uuid, r: GrantRequest) -> Result<Value, Failure> {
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
        Ok(json!({"token": token, "expiresAt": claims.exp, "signalUrl": self.signal_url}))
    }
}
