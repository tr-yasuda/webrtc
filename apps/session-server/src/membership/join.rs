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
    #[serde(default)]
    cancel: Option<bool>,
}

pub(super) struct Joined {
    pub(super) session: Session,
    pub(super) reply: Value,
    pub(super) snapshot: Value,
}

pub(super) async fn handle(
    app: &Membership,
    req: &Request<Join>,
    nonce: &str,
) -> Result<Joined, Failure> {
    let body = &req.body;
    if body.cancel == Some(false) || body.token.len() > 8192 || body.proof.len() > 8192 {
        return Err(Failure("BAD_REQUEST"));
    }
    let (target, admission) = app.verifier.verify(
        &body.token,
        &body.proof,
        nonce,
        crate::id(&req.request_id).ok_or(Failure("BAD_REQUEST"))?,
        &app.credentials,
    )?;
    let (session, room) = app.admit(target, admission, body.cancel.is_some()).await?;
    let id = session.id;
    let member = &room.members[&id];
    let members: Vec<_> = room
        .members
        .iter()
        .filter(|(_, m)| m.reason.is_none())
        .map(|(id, _)| id)
        .collect();
    let reply = json!({
        "type": "response", "op": req.op, "requestId": req.request_id, "status": "ok",
        "body": {"memberId": id, "generation": 0, "revision": room.revision}
    });
    let snapshot = json!({
        "type": "event", "op": "session.snapshot",
        "body": {
            "revision": room.revision, "self": member.status(id), "permissions": member.permissions,
            "members": members, "publications": [], "subscriptions": [],
            "placement": "idle", "connections": [], "routes": []
        }
    });
    Ok(Joined {
        session,
        reply,
        snapshot,
    })
}

impl Membership {
    async fn admit(
        &self,
        target: RoomId,
        request: Admission,
        cancel: bool,
    ) -> Result<(Session, Snapshot), Failure> {
        let binding = Binding {
            key: &request.key,
            jti: &request.jti,
        };
        let mut room = self.ledger.read(target, Some(&binding)).await?;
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
            self.ledger.commit(&room, Some(id), None).await?;
            return Err(Failure("MEMBER_ENDED"));
        }
        let (next, outcome) = current.decide(command);
        let record = JoinRecord {
            member: next.member(),
            canceled: next == Participation::Canceled,
        };
        match outcome {
            Outcome::Canceled => {
                self.ledger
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
                self.ledger
                    .commit(&room, Some(id), Some((&binding, record)))
                    .await?;
                Ok((Session { target, id, socket }, room))
            }
            _ => Err(Failure("INTERNAL_UNAVAILABLE")),
        }
    }
}
