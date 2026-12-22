use crate::{
    Failure,
    access::{Credentials, authenticate},
};
use crate::{failure::JsonBody, ownership::Owner};
use axum::{
    Json, Router,
    extract::State,
    http::{HeaderMap, StatusCode},
    response::IntoResponse,
    routing::post,
};
use etcd_client::{Compare, CompareOp, Txn, TxnOp};
use serde_json::json;
use uuid::Uuid;

#[derive(Clone, Copy, PartialEq, Eq)]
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
pub struct Rooms(Owner);
impl Rooms {
    pub fn new(db: Owner) -> Self {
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
            .db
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
            .when([
                self.0.guard(),
                Compare::version(index.clone(), CompareOp::Equal, 0),
            ])
            .and_then([
                TxnOp::put(
                    index.clone(),
                    serde_json::to_vec(&room).map_err(|_| UNAVAILABLE)?,
                    None,
                ),
                TxnOp::put(format!("{prefix}revision"), "0", None),
            ]);
        let mut db = self.0.db.clone();
        if db.txn(tx).await.map_err(|_| UNAVAILABLE)?.succeeded() {
            return Ok(room);
        }
        let rows = db.get(index, None).await.map_err(|_| UNAVAILABLE)?;
        serde_json::from_slice(rows.kvs().first().ok_or(UNAVAILABLE)?.value())
            .map_err(|_| UNAVAILABLE)
    }
}

async fn create(
    State((credentials, rooms)): State<(Credentials, Rooms)>,
    headers: HeaderMap,
    body: JsonBody<serde_json::Value>,
) -> Result<impl IntoResponse, Failure> {
    if body?.0 != json!({}) {
        return Err(Failure("BAD_REQUEST"));
    }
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
