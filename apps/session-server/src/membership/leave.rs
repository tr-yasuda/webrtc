use super::{Membership, Session};
use crate::Failure;
use room_membership::Command;
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Leave {}

impl Session {
    pub(super) async fn leave(&self, app: &Membership, request_id: Uuid) -> Result<Value, Failure> {
        let state = self
            .change(
                app,
                Command::Leave {
                    socket: self.socket,
                },
            )
            .await?;
        Ok(json!({
            "type": "response",
            "op": "session.leave",
            "requestId": request_id,
            "status": "ok",
            "body": state.members[&self.id].status(self.id),
            "revision": state.revision
        }))
    }
}
