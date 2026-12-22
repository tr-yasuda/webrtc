mod disconnect;
mod join;
mod leave;
mod ledger;
mod socket;
mod status;
use crate::{Failure, access::Credentials, grants::Verifier, rooms::RoomId};
use axum::{Router, routing::get};
use ledger::{Ledger, Snapshot};
use room_membership::{Command, Outcome};
use uuid::Uuid;

#[derive(Clone)]
struct Membership {
    credentials: Credentials,
    app_origin: String,
    verifier: Verifier,
    ledger: Ledger,
}

pub fn routes(
    credentials: Credentials,
    app_origin: String,
    verifier: Verifier,
    db: etcd_client::Client,
) -> Router {
    let state = Membership {
        credentials,
        app_origin,
        verifier,
        ledger: Ledger(db),
    };
    Router::new()
        .route("/v1/rooms/{room}/members/{member}", get(status::get))
        .route("/v1/signal", get(socket::upgrade))
        .with_state(state)
}

struct Session {
    target: RoomId,
    id: Uuid,
    socket: u64,
}

impl Session {
    async fn change(&self, app: &Membership, command: Command) -> Result<Snapshot, Failure> {
        let mut room = app.ledger.read(self.target, None).await?;
        let member = room.members.get_mut(&self.id).ok_or(Failure("NOT_FOUND"))?;
        let (next, outcome) = member.participation(self.id)?.decide(command);
        match outcome {
            Outcome::Ended(_) => room.revision += 1,
            Outcome::Disconnected => (),
            Outcome::Unchanged => return Ok(room),
            _ => return Err(Failure("STALE_GENERATION")),
        }
        member.apply(next);
        app.ledger.commit(&room, Some(self.id), None).await?;
        Ok(room)
    }
}
