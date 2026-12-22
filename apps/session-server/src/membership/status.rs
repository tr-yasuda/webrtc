use super::{Membership, ledger::Member};
use crate::{Failure, access::credential, rooms::RoomId};
use axum::{
    Json,
    extract::{Path, State},
    http::HeaderMap,
};
use serde_json::Value;
use uuid::Uuid;

impl Member {
    pub(super) fn status(&self, id: Uuid) -> serde_json::Value {
        use serde_json::json;
        match &self.reason {
            Some(reason) => {
                json!({"memberId": id, "status": "ended", "reason": reason, "generation": 0})
            }
            None => {
                json!({"memberId": id, "status": "active", "resumeUntil": self.resume_until, "generation": 0})
            }
        }
    }
}

pub(super) async fn get(
    State(app): State<Membership>,
    h: HeaderMap,
    Path((room, id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Value>, Failure> {
    let c = credential(&app.credentials, &h)?;
    let state = app
        .ledger
        .read(
            RoomId {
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
