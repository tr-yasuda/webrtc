use super::{Claims, Confirmation, Permissions, PublicKey};
use crate::{
    Failure,
    access::{Credential, Credentials, authenticate},
    failure::{JsonBody, RouteParams},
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
    #[serde(deserialize_with = "crate::failure::object")]
    permissions: Permissions,
    #[serde(deserialize_with = "crate::failure::object")]
    public_key: PublicKey,
}

#[derive(Deserialize)]
#[serde(transparent)]
struct GrantBody(#[serde(deserialize_with = "crate::failure::object")] GrantRequest);

async fn grant(
    State(app): State<Grants>,
    headers: HeaderMap,
    path: RouteParams<String>,
    body: JsonBody<GrantBody>,
) -> Result<impl IntoResponse, Failure> {
    let Path(room) = path?;
    let room = crate::id(&room).ok_or(Failure("BAD_REQUEST"))?;
    let Json(GrantBody(req)) = body?;
    let credential = authenticate(&app.credentials, &headers)?;

    app.rooms
        .require(RoomId {
            tenant: credential.tenant,
            room,
        })
        .await?;
    credential.allow("grant")?;
    let grant = app.signer.issue(credential, room, req)?;
    Ok((
        StatusCode::CREATED,
        [(header::CACHE_CONTROL, "no-store")],
        Json(grant),
    ))
}

impl Signer {
    fn issue(
        &self,
        credential: &Credential,
        room: Uuid,
        request: GrantRequest,
    ) -> Result<Value, Failure> {
        if request.purpose != "join"
            || request.subject.is_empty()
            || request.subject.chars().count() > 128
        {
            return Err(Failure("BAD_REQUEST"));
        }
        request.public_key.verifier()?;
        let iat = now() / 1000;
        credential.require_valid_at(iat)?;
        let claims = Claims {
            iss: self.origin.clone(),
            aud: self.audience.clone(),
            sub: request.subject,
            tenant_id: credential.tenant,
            room_id: room,
            credential_id: credential.id,
            purpose: request.purpose,
            permissions: request.permissions,
            iat,
            nbf: iat - 1,
            exp: iat + 60,
            jti: B64.encode(rand::random::<[u8; 16]>()),
            cnf: Confirmation {
                jwk: request.public_key,
            },
        };
        let mut header = Header::new(Algorithm::ES256);
        header.typ = Some("sfu-grant+jwt".into());
        header.kid = Some(self.kid.clone());
        let token =
            encode(&header, &claims, &self.signing).map_err(|_| Failure("INTERNAL_UNAVAILABLE"))?;
        Ok(json!({"token": token, "expiresAt": claims.exp, "signalUrl": self.signal_url}))
    }
}
