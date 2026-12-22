use super::{Membership, ledger::Member};
use crate::{Failure, access::authenticate, failure::RouteParams, rooms::RoomId};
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
                json!({"memberId": id, "status": "active", "resumeUntil": self.resume_until.map(|millis| millis / 1000), "generation": 0})
            }
        }
    }
}

pub(super) async fn get(
    State(app): State<Membership>,
    headers: HeaderMap,
    path: RouteParams<(String, String)>,
) -> Result<Json<Value>, Failure> {
    let Path((room, id)) = path?;
    let room = crate::id(&room).ok_or(Failure("BAD_REQUEST"))?;
    let id = crate::id(&id).ok_or(Failure("BAD_REQUEST"))?;
    let credential = authenticate(&app.credentials, &headers)?;
    let target = RoomId {
        tenant: credential.tenant,
        room,
    };
    let member = app.ledger.member(target, id).await?;
    credential.allow("read")?;
    Ok(Json(member.status(id)))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::grants::Permissions;

    #[test]
    fn recovery_deadline_is_reported_in_unix_seconds() {
        let member = Member {
            owner: 1,
            resume_until: Some(1_800_000_060_000),
            reason: None,
            permissions: Permissions {
                publish: false,
                subscribe: false,
            },
        };
        assert_eq!(member.status(Uuid::new_v4())["resumeUntil"], 1_800_000_060);
    }
}
