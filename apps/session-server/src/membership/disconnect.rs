use super::{Membership, Session};
use crate::{Failure, now};
use room_membership::Command;
use tokio::time::{Duration, sleep};

impl Membership {
    pub(super) async fn recover(&self, lost_at: u64) -> Result<(), Failure> {
        let mut pending = Vec::new();
        let mut cursor = "/v1/".to_owned();
        while let Some((next, sessions)) = self.ledger.live_sessions(cursor).await? {
            for session in sessions {
                self.last_socket
                    .fetch_max(session.socket, std::sync::atomic::Ordering::Relaxed);
                let until = session.record_loss(self, lost_at).await?;
                pending.push((session, until));
            }
            cursor = next;
        }
        // 走査中に期限を迎えた参加も、受付開始前に台帳で終了させる。
        pending.sort_unstable_by_key(|(_, until)| *until);
        for (session, until) in pending {
            if until <= now() {
                session.change(self, Command::Expire { now: now() }).await?;
            } else {
                session.schedule_expiry(self, until);
            }
        }
        Ok(())
    }
}

impl Session {
    pub(super) fn schedule_expiry(self, app: &Membership, until: u64) {
        let app = app.clone();
        tokio::spawn(async move { self.expire(&app, until).await });
    }

    async fn record_loss(&self, app: &Membership, at: u64) -> Result<u64, Failure> {
        let room = self
            .change(
                app,
                Command::Disconnect {
                    socket: self.socket,
                    at,
                },
            )
            .await?;
        room.members[&self.id]
            .resume_until
            .ok_or(Failure("INTERNAL_UNAVAILABLE"))
    }

    pub(super) async fn disconnect(self, app: &Membership) {
        self.disconnect_at(app, now()).await;
    }

    pub(super) fn reconcile_join(self, app: &Membership, version: i64) {
        let app = app.clone();
        let lost_at = now();
        tokio::spawn(async move {
            while app.ledger.fence_join(self.target, version).await.is_err() {
                sleep(Duration::from_millis(250)).await;
            }
            self.disconnect_at(&app, lost_at).await;
        });
    }

    async fn disconnect_at(self, app: &Membership, lost_at: u64) {
        loop {
            match self.record_loss(app, lost_at).await {
                Ok(until) => return self.expire(app, until).await,
                Err(Failure("INTERNAL_UNAVAILABLE")) => sleep(Duration::from_millis(250)).await,
                Err(_) => return,
            }
        }
    }

    async fn expire(self, app: &Membership, until: u64) {
        loop {
            sleep(Duration::from_millis(until.saturating_sub(now()))).await;
            if now() < until {
                continue;
            }
            match self.change(app, Command::Expire { now: now() }).await {
                Err(Failure("INTERNAL_UNAVAILABLE")) => sleep(Duration::from_millis(250)).await,
                _ => return,
            }
        }
    }
}
