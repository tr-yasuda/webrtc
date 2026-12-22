use super::{Membership, Session};
use crate::{Failure, now};
use room_membership::Command;
use tokio::time::{Duration, sleep};

impl Session {
    pub(super) async fn disconnect(self, app: &Membership) {
        let mut command = Command::Disconnect {
            socket: self.socket,
            at: now(),
        };
        loop {
            match self.change(app, command).await {
                Ok(room) => {
                    let Some(until) = room.members[&self.id].resume_until else {
                        return;
                    };
                    sleep(Duration::from_millis(until.saturating_sub(now()))).await;
                    command = Command::Expire { now: now() };
                }
                Err(Failure("INTERNAL_UNAVAILABLE")) => sleep(Duration::from_millis(250)).await,
                Err(_) => return,
            }
        }
    }
}
