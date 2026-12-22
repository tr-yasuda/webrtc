use crate::{
    Service, now,
    store::{Binding, Snapshot, Target},
};
use room_membership::{Command, EndReason, Outcome, Participation};
use serde::{Deserialize, Serialize};
use tokio::time::{Duration, sleep};
use uuid::Uuid;

#[derive(Copy, Clone, Debug)]
pub struct Failure(pub &'static str);

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Permissions {
    pub publish: bool,
    pub subscribe: bool,
}

pub struct Admission {
    pub key: String,
    pub jti: String,
    pub permissions: Permissions,
}

#[derive(Serialize, Deserialize)]
pub struct Member {
    pub owner: u64,
    pub resume_until: Option<u64>,
    pub reason: Option<String>,
    pub permissions: Permissions,
}

impl Member {
    pub fn status(&self, id: Uuid) -> serde_json::Value {
        use serde_json::json;
        match &self.reason {
            Some(reason) => json!({"memberId":id,"status":"ended","reason":reason,"generation":0}),
            None => {
                json!({"memberId":id,"status":"active","resumeUntil":self.resume_until,"generation":0})
            }
        }
    }
}

#[derive(Serialize, Deserialize)]
pub struct JoinRecord {
    member: Option<Uuid>,
    canceled: bool,
}

impl Member {
    fn participation(&self, member: Uuid) -> Result<Participation, Failure> {
        let reason = match self.reason.as_deref() {
            None => {
                return Ok(Participation::Active {
                    member,
                    owner: self.owner,
                    deadline: self.resume_until,
                });
            }
            Some("left") => EndReason::Left,
            Some("recoveryExpired") => EndReason::RecoveryExpired,
            _ => return Err(Failure("INTERNAL_UNAVAILABLE")),
        };
        Ok(Participation::Ended { member, reason })
    }
    fn apply(&mut self, state: Participation) {
        self.owner = state.owner().unwrap_or_default();
        self.resume_until = state.deadline();
        self.reason = state.reason().map(|r| {
            match r {
                EndReason::Left => "left",
                EndReason::RecoveryExpired => "recoveryExpired",
            }
            .into()
        });
    }
}

pub struct Session {
    target: Target,
    pub id: Uuid,
    socket: u64,
}

impl Service {
    pub async fn admit(
        &self,
        target: Target,
        request: Admission,
        cancel: bool,
    ) -> Result<(Session, Snapshot), Failure> {
        let binding = Binding {
            key: &request.key,
            jti: &request.jti,
        };
        let mut room = self.store.read(target, Some(&binding)).await?;
        if room.grant.as_ref().is_some_and(|key| key != binding.key) {
            return Err(Failure("GRANT_INVALID"));
        }
        let current = match room.join {
            None => Participation::Pending,
            Some(JoinRecord {
                member: None,
                canceled: true,
            }) => Participation::Canceled,
            Some(JoinRecord {
                member: Some(id),
                canceled: false,
            }) => room
                .members
                .get(&id)
                .ok_or(Failure("INTERNAL_UNAVAILABLE"))?
                .participation(id)?,
            _ => return Err(Failure("INTERNAL_UNAVAILABLE")),
        };
        let socket = rand::random_range(1..=u64::MAX);
        let command = if cancel {
            Command::Cancel { socket }
        } else {
            Command::Join {
                candidate: Uuid::new_v4(),
                socket,
            }
        };
        let (current, expiry) = current.decide(Command::Expire { now: now() });
        if matches!(expiry, Outcome::Ended(_)) {
            let id = current.member().ok_or(Failure("INTERNAL_UNAVAILABLE"))?;
            room.members
                .get_mut(&id)
                .ok_or(Failure("INTERNAL_UNAVAILABLE"))?
                .apply(current);
            room.revision += 1;
            self.store.commit(&room, Some(id), None).await?;
        }
        let (next, outcome) = current.decide(command);
        let record = JoinRecord {
            member: next.member(),
            canceled: next == Participation::Canceled,
        };
        match outcome {
            Outcome::Canceled => {
                self.store
                    .commit(&room, None, Some((&binding, record)))
                    .await?;
                Err(Failure("NOT_FOUND"))
            }
            Outcome::AlreadyEnded(_) => Err(Failure("MEMBER_ENDED")),
            Outcome::Admitted(id) => {
                if current == Participation::Pending {
                    if room.members.values().filter(|m| m.reason.is_none()).count() >= 128 {
                        return Err(Failure("CAPACITY_EXHAUSTED"));
                    }
                    room.revision += 1;
                }
                room.members
                    .entry(id)
                    .or_insert(Member {
                        owner: socket,
                        reason: None,
                        resume_until: None,
                        permissions: request.permissions,
                    })
                    .apply(next);
                self.store
                    .commit(&room, Some(id), Some((&binding, record)))
                    .await?;
                Ok((Session { target, id, socket }, room))
            }
            _ => Err(Failure("INTERNAL_UNAVAILABLE")),
        }
    }
}

impl Session {
    async fn change(&self, app: &Service, command: Command) -> Result<Snapshot, Failure> {
        let mut room = app.store.read(self.target, None).await?;
        let member = room.members.get_mut(&self.id).ok_or(Failure("NOT_FOUND"))?;
        let (next, outcome) = member.participation(self.id)?.decide(command);
        match outcome {
            Outcome::Ended(_) => room.revision += 1,
            Outcome::Disconnected => (),
            Outcome::Unchanged => return Ok(room),
            _ => return Err(Failure("STALE_GENERATION")),
        }
        member.apply(next);
        app.store.commit(&room, Some(self.id), None).await?;
        Ok(room)
    }

    pub async fn leave(&self, app: &Service) -> Result<Snapshot, Failure> {
        self.change(
            app,
            Command::Leave {
                socket: self.socket,
            },
        )
        .await
    }

    pub async fn disconnect(self, app: &Service) {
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
