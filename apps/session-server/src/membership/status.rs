use super::{Membership, ledger::Member};
use crate::{Failure, access::authenticate, rooms::RoomId};
use axum::{
    Json,
    extract::{Path, State},
    http::HeaderMap,
};
use serde_json::{Value, json};
use uuid::Uuid;

impl Member {
    pub(super) fn status(&self, id: Uuid) -> Value {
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
    headers: HeaderMap,
    Path((room, id)): Path<(Uuid, Uuid)>,
) -> Result<Json<Value>, Failure> {
    let credential = authenticate(&app.credentials, &headers)?;
    let target = RoomId {
        tenant: credential.tenant,
        room,
    };
    let state = app.ledger.read(target, None).await?;
    let member = state.members.get(&id).ok_or(Failure("NOT_FOUND"))?;
    credential.allow("read")?;
    Ok(Json(member.status(id)))
}
