use super::{
    Membership, Session,
    ledger::{Binding, JoinRecord, Member, Snapshot},
    socket::Request,
};
use crate::{Failure, grants::Admission, now, rooms::RoomId};
use room_membership::{Command, Outcome, Participation};
use serde::Deserialize;
use serde_json::{Value, json};
use uuid::Uuid;

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub(super) struct Join {
    token: String,
    proof: String,
    #[serde(default, deserialize_with = "cancel_flag")]
    cancel: bool,
}

fn cancel_flag<'de, D: serde::Deserializer<'de>>(input: D) -> Result<bool, D::Error> {
    if bool::deserialize(input)? {
        Ok(true)
    } else {
        Err(serde::de::Error::custom("cancel must be true when present"))
    }
}

pub(super) struct Joined {
    pub(super) session: Session,
    pub(super) reply: Value,
    pub(super) snapshot: Value,
    pub(super) revision: u64,
}

pub(super) async fn handle(
    app: &Membership,
    req: &Request<Join>,
    nonce: &str,
    socket: u64,
) -> Result<Joined, Failure> {
    let body = &req.body;
    if body.token.len() > 8192 || body.proof.len() > 8192 {
        return Err(Failure("BAD_REQUEST"));
    }
    let (target, admission) = app.verifier.verify(
        &body.token,
        &body.proof,
        nonce,
        req.request_id,
        &app.credentials,
    )?;
    let (session, room) = app.admit(target, admission, body.cancel, socket).await?;
    Ok(Joined::new(session, &room, req))
}

impl Joined {
    fn new(session: Session, room: &Snapshot, req: &Request<Join>) -> Self {
        let id = session.id;
        let reply = json!({
            "type": "response", "op": req.op, "requestId": req.request_id, "status": "ok",
            "body": {"memberId": id, "generation": 0, "revision": room.revision}
        });
        let snapshot = room.snapshot(id);
        Self {
            session,
            reply,
            snapshot,
            revision: room.revision,
        }
    }
}

impl Snapshot {
    pub(super) fn snapshot(&self, id: Uuid) -> Value {
        let member = &self.members[&id];
        let members: Vec<_> = self
            .members
            .iter()
            .filter(|(_, m)| m.reason.is_none())
            .map(|(id, _)| id)
            .collect();
        json!({
            "type": "event", "op": "session.snapshot",
            "body": {
                "revision": self.revision, "self": member.status(id), "permissions": member.permissions,
                "members": members, "publications": [], "subscriptions": [],
                "placement": "idle", "connections": [], "routes": []
            }
        })
    }
}

impl Membership {
    async fn admit(
        &self,
        target: RoomId,
        request: Admission,
        cancel: bool,
        socket: u64,
    ) -> Result<(Session, Snapshot), Failure> {
        let binding = Binding {
            key: &request.key,
            jti: &request.jti,
        };
        let mut room = self.ledger.read(target, Some(&binding)).await?;
        let current = room.participation(&binding)?;
        let command = if cancel {
            Command::Cancel { socket }
        } else {
            Command::Join {
                candidate: Uuid::new_v4(),
                socket,
            }
        };
        let applied_at = now();
        check_application(applied_at, request.expires_at)?;
        let (next, outcome) = decide_admission(current, command, applied_at);
        if matches!(outcome, Outcome::Ended(_)) {
            let id = next.member().ok_or(Failure("INTERNAL_UNAVAILABLE"))?;
            room.members
                .get_mut(&id)
                .ok_or(Failure("INTERNAL_UNAVAILABLE"))?
                .apply(next);
            room.revision += 1;
            self.ledger.commit(&room, Some(id), None).await?;
            return Err(Failure("MEMBER_ENDED"));
        }
        let record = JoinRecord {
            applied_at: Some(applied_at),
            member: next.member(),
            canceled: next == Participation::Canceled,
        };
        match outcome {
            Outcome::StaleOwner => Err(Failure("STALE_GENERATION")),
            Outcome::Canceled => {
                self.ledger
                    .commit(&room, None, Some((&binding, record)))
                    .await?;
                Err(Failure("NOT_FOUND"))
            }
            Outcome::AlreadyEnded(_) => Err(Failure("MEMBER_ENDED")),
            Outcome::Admitted(id) => {
                if current == Participation::Pending {
                    check_capacity(room.members.values().filter(|m| m.reason.is_none()).count())?;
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
                let session = Session { target, id, socket };
                if let Err(error) = self
                    .ledger
                    .commit(&room, Some(id), Some((&binding, record)))
                    .await
                {
                    session.reconcile_join(self, room.version);
                    return Err(error);
                }
                if let Some(until) = next.deadline() {
                    session.clone().schedule_expiry(self, until);
                }
                Ok((session, room))
            }
            _ => Err(Failure("INTERNAL_UNAVAILABLE")),
        }
    }
}

fn decide_admission(
    current: Participation,
    command: Command,
    applied_at: u64,
) -> (Participation, Outcome) {
    let expiry = current.decide(Command::Expire { now: applied_at });
    if matches!(expiry.1, Outcome::Ended(_)) {
        return expiry;
    }
    current.decide(command)
}

fn check_application(at: u64, expires_at: u64) -> Result<(), Failure> {
    const CLOCK_SKEW_MS: u64 = 100;
    if at.saturating_add(CLOCK_SKEW_MS) >= expires_at.saturating_mul(1000) {
        return Err(Failure("GRANT_EXPIRED"));
    }
    Ok(())
}

fn check_capacity(active: usize) -> Result<(), Failure> {
    if active >= 128 {
        return Err(Failure("RESOURCE_LIMIT"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_retry_cannot_clear_recovery_expiry_at_application_time() {
        let member = Uuid::new_v4();
        let disconnected = Participation::Active {
            member,
            owner: 1,
            deadline: Some(61_000),
        };
        let retry = Command::Join {
            candidate: Uuid::new_v4(),
            socket: 2,
        };
        assert_eq!(
            decide_admission(disconnected, retry, 60_999).1,
            Outcome::Admitted(member)
        );
        for at in [61_000, 61_001] {
            let (next, outcome) = decide_admission(disconnected, retry, at);
            assert_eq!(
                outcome,
                Outcome::Ended(room_membership::EndReason::RecoveryExpired)
            );
            assert_eq!(next.owner(), None);
        }
    }

    #[test]
    fn first_application_accounts_for_clock_skew() {
        assert!(check_application(60_899, 61).is_ok());
        assert!(matches!(
            check_application(60_900, 61),
            Err(Failure("GRANT_EXPIRED"))
        ));
    }

    #[test]
    fn the_member_limit_is_not_a_transient_placement_failure() {
        check_capacity(127).unwrap();
        assert!(matches!(
            check_capacity(128),
            Err(Failure("RESOURCE_LIMIT"))
        ));
    }

    #[test]
    fn an_explicit_null_is_not_an_ordinary_join() {
        let body = json!({"token":"a.b.c","proof":"d.e.f","cancel":null});
        assert!(serde_json::from_value::<Join>(body).is_err());
    }
}
