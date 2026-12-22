use crate::{
    Failure,
    access::{Credentials, authenticate},
};
use axum::{
    Json, Router,
    extract::State,
    http::{HeaderMap, StatusCode},
    response::IntoResponse,
    routing::post,
};
use etcd_client::{Client, Compare, CompareOp, Txn, TxnOp};
use serde::Deserialize;
use serde_json::json;
use uuid::Uuid;

#[derive(Clone, Copy)]
pub struct RoomId {
    pub tenant: Uuid,
    pub room: Uuid,
}

impl RoomId {
    pub fn prefix(self) -> String {
        format!("/v1/{}/rooms/{}/", self.tenant, self.room)
    }
}

const UNAVAILABLE: Failure = Failure("INTERNAL_UNAVAILABLE");

#[derive(Clone)]
pub struct Rooms(Client);
impl Rooms {
    pub fn new(db: Client) -> Self {
        Self(db)
    }

    pub fn routes(&self, credentials: Credentials) -> Router {
        Router::new()
            .route("/v1/rooms", post(create))
            .with_state((credentials, self.clone()))
    }

    pub async fn require(&self, id: RoomId) -> Result<(), Failure> {
        let key = format!("{}revision", id.prefix());
        let result = self
            .0
            .clone()
            .get(key, None)
            .await
            .map_err(|_| UNAVAILABLE)?;
        if result.kvs().is_empty() {
            return Err(Failure("NOT_FOUND"));
        }
        Ok(())
    }

    async fn create(&self, tenant: Uuid, key: Uuid) -> Result<Uuid, Failure> {
        let index = format!("/v1/{tenant}/create/{key}");
        let room = Uuid::new_v4();
        let prefix = RoomId { tenant, room }.prefix();
        let tx = Txn::new()
            .when([Compare::version(index.clone(), CompareOp::Equal, 0)])
            .and_then([
                TxnOp::put(
                    index.clone(),
                    serde_json::to_vec(&room).map_err(|_| UNAVAILABLE)?,
                    None,
                ),
                TxnOp::put(format!("{prefix}revision"), "0", None),
            ]);
        let mut db = self.0.clone();
        if db.txn(tx).await.map_err(|_| UNAVAILABLE)?.succeeded() {
            return Ok(room);
        }
        let rows = db.get(index, None).await.map_err(|_| UNAVAILABLE)?;
        serde_json::from_slice(rows.kvs().first().ok_or(UNAVAILABLE)?.value())
            .map_err(|_| UNAVAILABLE)
    }
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Empty {}
async fn create(
    State((credentials, rooms)): State<(Credentials, Rooms)>,
    headers: HeaderMap,
    Json(_): Json<Empty>,
) -> Result<impl IntoResponse, Failure> {
    let credential = authenticate(&credentials, &headers)?;
    credential.allow("create")?;
    let key = headers
        .get("idempotency-key")
        .and_then(|s| s.to_str().ok())
        .and_then(crate::id)
        .ok_or(Failure("BAD_REQUEST"))?;
    let room = rooms.create(credential.tenant, key).await?;
    Ok((
        StatusCode::CREATED,
        Json(json!({"tenantId": credential.tenant, "roomId": room})),
    ))
}
