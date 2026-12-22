mod disconnect;
mod join;
mod leave;
mod ledger;
mod socket;
mod status;
use crate::{Failure, access::Credentials, grants::Verifier, rooms::RoomId};
use axum::{Router, routing::get};
use ledger::{Change, Ledger, Snapshot};
use room_membership::{Command, Outcome};
use std::sync::{Arc, atomic::AtomicU64};
use uuid::Uuid;

#[derive(Clone)]
struct Membership {
    credentials: Credentials,
    app_origin: String,
    verifier: Verifier,
    ledger: Ledger,
    last_socket: Arc<AtomicU64>,
}

pub async fn routes(
    credentials: Credentials,
    app_origin: String,
    verifier: Verifier,
    owner: crate::ownership::Owner,
    lost_at: u64,
) -> Result<Router, Failure> {
    let state = Membership {
        credentials,
        app_origin,
        verifier,
        ledger: Ledger::new(owner),
        last_socket: Arc::default(),
    };
    state.recover(lost_at).await?;
    Ok(Router::new()
        .route("/v1/rooms/{room}/members/{member}", get(status::get))
        .route("/v1/signal", get(socket::upgrade))
        .with_state(state))
}

#[derive(Clone)]
struct Session {
    target: RoomId,
    id: Uuid,
    socket: u64,
}

impl Session {
    async fn change(&self, app: &Membership, command: Command) -> Result<Snapshot, Failure> {
        let mut room = app.ledger.read(self.target, None).await?;
        let member = room
            .members
            .get_mut(&self.id)
            .filter(|member| member.owner == self.socket)
            .ok_or(Failure("STALE_GENERATION"))?;
        // 切断の記録後に応答だけを失った場合も、最初に保存した期限を引き継ぐ。
        if matches!(command, Command::Disconnect { .. }) && member.resume_until.is_some() {
            return Ok(room);
        }
        let (next, outcome) = member.participation(self.id)?.decide(command);
        match outcome {
            Outcome::Ended(_) => room.revision += 1,
            Outcome::Disconnected => (),
            Outcome::Unchanged => return Ok(room),
            _ => return Err(Failure("STALE_GENERATION")),
        }
        member.apply(next);
        app.ledger.commit(&room, Change::Member(self.id)).await?;
        Ok(room)
    }
}
