use crate::{Failure, grants::Permissions, rooms::RoomId};
use etcd_client::{
    Compare, CompareOp, GetOptions, GetResponse, PutOptions, Txn, TxnOp, TxnOpResponse::Get,
};
use room_membership::{EndReason, Participation};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use std::collections::BTreeMap;
use tokio::{
    sync::broadcast,
    time::{Duration, Instant, Interval, interval_at},
};
use uuid::Uuid;

#[derive(Clone)]
pub(super) struct Ledger {
    owner: crate::ownership::Owner,
    changes: broadcast::Sender<(RoomId, u64)>,
}

#[derive(Serialize, Deserialize)]
pub(super) struct Member {
    pub(super) owner: u64,
    pub(super) resume_until: Option<u64>,
    pub(super) reason: Option<String>,
    pub(super) permissions: Permissions,
}

#[derive(Serialize, Deserialize)]
struct JoinRecord {
    applied_at: Option<u64>,
    member: Option<Uuid>,
    canceled: bool,
}

impl Member {
    pub(super) fn participation(&self, member: Uuid) -> Result<Participation, Failure> {
        match (self.reason.as_deref(), self.owner, self.resume_until) {
            (None, owner, deadline) if owner != 0 => Ok(Participation::Active {
                member,
                owner,
                deadline,
            }),
            (Some("left"), 0, None) => Ok(Participation::Ended {
                member,
                reason: EndReason::Left,
            }),
            (Some("recoveryExpired"), 0, None) => Ok(Participation::Ended {
                member,
                reason: EndReason::RecoveryExpired,
            }),
            _ => Err(UNAVAILABLE),
        }
    }

    pub(super) fn apply(&mut self, state: Participation) {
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

pub(super) struct Snapshot {
    target: RoomId,
    pub(super) version: i64,
    pub(super) revision: u64,
    pub(super) members: BTreeMap<Uuid, Member>,
    join: Option<JoinRecord>,
    grant: Option<String>,
}

impl Snapshot {
    pub(super) fn participation(&self, binding: &Binding<'_>) -> Result<Participation, Failure> {
        if self.grant.as_ref().is_some_and(|key| key != binding.key) {
            return Err(Failure("GRANT_INVALID"));
        }
        match &self.join {
            None => Ok(Participation::Pending),
            Some(JoinRecord {
                member: None,
                canceled: true,
                ..
            }) => Ok(Participation::Canceled),
            Some(JoinRecord {
                member: Some(id),
                canceled: false,
                ..
            }) => self.members.get(id).ok_or(UNAVAILABLE)?.participation(*id),
            _ => Err(UNAVAILABLE),
        }
    }
}

pub(super) enum Change<'a> {
    Member(Uuid),
    Admit {
        binding: Binding<'a>,
        member: Uuid,
        applied_at: u64,
    },
    Cancel {
        binding: Binding<'a>,
        applied_at: u64,
    },
}

pub(super) struct Binding<'a> {
    pub(super) key: &'a str,
    pub(super) jti: &'a str,
}

const UNAVAILABLE: Failure = Failure("INTERNAL_UNAVAILABLE");

fn decode<T: DeserializeOwned>(bytes: &[u8]) -> Result<T, Failure> {
    serde_json::from_slice(bytes).map_err(|_| UNAVAILABLE)
}

fn decode_optional<T: DeserializeOwned>(response: &GetResponse) -> Result<Option<T>, Failure> {
    response
        .kvs()
        .first()
        .map(|row| decode(row.value()))
        .transpose()
}

fn put(key: String, value: impl Serialize) -> Result<TxnOp, Failure> {
    Ok(TxnOp::put(
        key,
        serde_json::to_vec(&value).map_err(|_| UNAVAILABLE)?,
        None,
    ))
}

impl Ledger {
    pub(super) fn new(owner: crate::ownership::Owner) -> Self {
        let (changes, _) = broadcast::channel(128);
        Self { owner, changes }
    }

    pub(super) fn subscribe(&self) -> RoomUpdates {
        let period = Duration::from_secs(15);
        RoomUpdates {
            changes: self.changes.subscribe(),
            reconcile: interval_at(Instant::now() + period, period),
        }
    }

    async fn revision(&self, target: RoomId) -> Result<u64, Failure> {
        let key = format!("{}revision", target.prefix());
        let result = self
            .owner
            .db
            .clone()
            .get(key, None)
            .await
            .map_err(|_| UNAVAILABLE)?;
        decode(result.kvs().first().ok_or(UNAVAILABLE)?.value())
    }

    pub(super) async fn live_sessions(
        &self,
        cursor: String,
    ) -> Result<Option<(String, Vec<super::Session>)>, Failure> {
        let options = GetOptions::new().with_range("/v10").with_limit(256);
        let page = self
            .owner
            .db
            .clone()
            .get(cursor, Some(options))
            .await
            .map_err(|_| UNAVAILABLE)?;
        let Some(last) = page.kvs().last() else {
            return Ok(None);
        };
        let next = format!("{}\0", last.key_str().map_err(|_| UNAVAILABLE)?);
        let mut sessions = Vec::new();
        for row in page.kvs() {
            let key = row.key_str().map_err(|_| UNAVAILABLE)?;
            let parts: Vec<_> = key.split('/').collect();
            let ["", "v1", tenant, "rooms", room, "members", id] = parts.as_slice() else {
                continue;
            };
            let target = RoomId {
                tenant: crate::id(tenant).ok_or(UNAVAILABLE)?,
                room: crate::id(room).ok_or(UNAVAILABLE)?,
            };
            let id = crate::id(id).ok_or(UNAVAILABLE)?;
            let member: Member = decode(row.value())?;
            if let Some(socket) = member.participation(id)?.owner() {
                sessions.push(super::Session { target, id, socket });
            }
        }
        Ok(Some((next, sessions)))
    }

    pub(super) async fn member(&self, target: RoomId, id: Uuid) -> Result<Member, Failure> {
        let key = format!("{}members/{id}", target.prefix());
        let result = self
            .owner
            .db
            .clone()
            .get(key, None)
            .await
            .map_err(|_| UNAVAILABLE)?;
        let row = result.kvs().first().ok_or(Failure("NOT_FOUND"))?;
        let member: Member = decode(row.value())?;
        member.participation(id)?;
        Ok(member)
    }

    pub(super) async fn read(
        &self,
        target: RoomId,
        binding: Option<&Binding<'_>>,
    ) -> Result<Snapshot, Failure> {
        let prefix = target.prefix();
        let mut db = self.owner.db.clone();
        let get = |path: &str| TxnOp::get(format!("{prefix}{path}"), None);
        let mut reads = vec![get("revision"), get("active")];
        if let Some(binding) = binding {
            reads.push(get(&format!("joins/{}", binding.key)));
            reads.push(get(&format!("grants/{}", binding.jti)));
        }
        let txn = db
            .txn(Txn::new().and_then(reads))
            .await
            .map_err(|_| UNAVAILABLE)?;
        let results = txn.op_responses();
        let [Get(meta), Get(active), lookups @ ..] = results.as_slice() else {
            return Err(UNAVAILABLE);
        };
        let meta = meta.kvs().first().ok_or(Failure("NOT_FOUND"))?;
        let (join, grant): (Option<JoinRecord>, Option<String>) = match (binding, lookups) {
            (None, []) => (None, None),
            (Some(_), [Get(join), Get(grant)]) => (decode_optional(join)?, decode_optional(grant)?),
            _ => return Err(UNAVAILABLE),
        };
        let lookup = join.as_ref().and_then(|record| record.member);
        let revision = txn.header().ok_or(UNAVAILABLE)?.revision();
        let mut members: BTreeMap<Uuid, Member> = match active.kvs().first() {
            Some(index) if index.mod_revision() == meta.mod_revision() => decode(index.value())?,
            _ => self.legacy_members(&prefix, revision).await?,
        };
        for (id, member) in &members {
            if member.participation(*id)?.owner().is_none() {
                return Err(UNAVAILABLE);
            }
        }
        if let Some(id) = lookup
            && !members.contains_key(&id)
        {
            let record = db
                .get(
                    format!("{prefix}members/{id}"),
                    Some(GetOptions::new().with_revision(revision)),
                )
                .await
                .map_err(|_| UNAVAILABLE)?;
            let member: Member = decode(record.kvs().first().ok_or(UNAVAILABLE)?.value())?;
            if member.participation(id)?.owner().is_some() {
                return Err(UNAVAILABLE);
            }
            members.insert(id, member);
        }
        Ok(Snapshot {
            target,
            version: meta.mod_revision(),
            revision: decode(meta.value())?,
            members,
            join,
            grant,
        })
    }

    // 旧形式の台帳には active がない。次の書き込みで同じ版の索引を保存する。
    async fn legacy_members(
        &self,
        prefix: &str,
        revision: i64,
    ) -> Result<BTreeMap<Uuid, Member>, Failure> {
        let mut members = BTreeMap::new();
        let mut db = self.owner.db.clone();
        let options = GetOptions::new()
            .with_prefix()
            .with_revision(revision)
            .with_limit(256);
        let mut page = db
            .get(format!("{prefix}members/"), Some(options))
            .await
            .map_err(|_| UNAVAILABLE)?;
        loop {
            for row in page.kvs() {
                let key = row.key_str().map_err(|_| UNAVAILABLE)?;
                let id = key
                    .rsplit('/')
                    .next()
                    .and_then(crate::id)
                    .ok_or(UNAVAILABLE)?;
                let member: Member = decode(row.value())?;
                if member.participation(id)?.owner().is_some() {
                    members.insert(id, member);
                }
            }
            if !page.more() {
                break;
            }
            // 後続ページも最初の取引と同じ版で読み、途中の入退室を混ぜない。
            let last = page.kvs().last().ok_or(UNAVAILABLE)?;
            let cursor = format!("{}\0", last.key_str().map_err(|_| UNAVAILABLE)?);
            let options = GetOptions::new()
                .with_range(format!("{prefix}members0"))
                .with_revision(revision)
                .with_limit(256);
            page = db
                .get(cursor, Some(options))
                .await
                .map_err(|_| UNAVAILABLE)?;
        }
        Ok(members)
    }

    pub(super) async fn fence_join(&self, target: RoomId, version: i64) -> Result<(), Failure> {
        // 応答消失後の再読より遅く Join が確定しないよう、同じ版を条件に先に更新する。
        // 版が既に進んでいれば、その Join が今後この条件で確定することはない。
        let key = format!("{}revision", target.prefix());
        let tx = Txn::new()
            .when([
                self.owner.guard(),
                Compare::mod_revision(key.clone(), CompareOp::Equal, version),
            ])
            .and_then([TxnOp::put(
                key,
                "",
                Some(PutOptions::new().with_ignore_value()),
            )]);
        self.owner
            .db
            .clone()
            .txn(tx)
            .await
            .map_err(|_| UNAVAILABLE)?;
        Ok(())
    }

    pub(super) async fn commit(&self, state: &Snapshot, change: Change<'_>) -> Result<(), Failure> {
        let prefix = state.target.prefix();
        let revision = format!("{prefix}revision");
        // 公開 revision が変わらない所有者の交代も、etcd の更新版で競合を検出する。
        let guard = Compare::mod_revision(revision.clone(), CompareOp::Equal, state.version);
        let active: BTreeMap<_, _> = state
            .members
            .iter()
            .filter(|(_, member)| member.reason.is_none())
            .collect();
        let mut writes = vec![
            put(revision, state.revision)?,
            put(format!("{prefix}active"), active)?,
        ];
        let changed_member = match &change {
            Change::Member(id) | Change::Admit { member: id, .. } => Some(*id),
            Change::Cancel { .. } => None,
        };
        if let Some(id) = changed_member {
            writes.push(put(
                format!("{prefix}members/{id}"),
                state.members.get(&id).ok_or(UNAVAILABLE)?,
            )?);
        }
        if let Change::Admit {
            binding,
            applied_at,
            ..
        }
        | Change::Cancel {
            binding,
            applied_at,
        } = change
        {
            let first_applied_at = state.join.as_ref().and_then(|record| record.applied_at);
            let record = JoinRecord {
                applied_at: Some(first_applied_at.unwrap_or(applied_at)),
                member: changed_member,
                canceled: changed_member.is_none(),
            };
            writes.push(put(format!("{prefix}joins/{}", binding.key), record)?);
            writes.push(put(format!("{prefix}grants/{}", binding.jti), binding.key)?);
        }
        let tx = Txn::new()
            .when([self.owner.guard(), guard])
            .and_then(writes);
        let result = self.owner.db.clone().txn(tx).await;
        // 応答を失っても取引が確定した可能性がある。通知先は台帳を再読して版を照合する。
        if changed_member.is_some() {
            let _ = self.changes.send((state.target, state.revision));
        }
        if !result.map_err(|_| UNAVAILABLE)?.succeeded() {
            return Err(UNAVAILABLE);
        }
        Ok(())
    }
}

pub(super) struct RoomUpdates {
    changes: broadcast::Receiver<(RoomId, u64)>,
    reconcile: Interval,
}

impl RoomUpdates {
    pub(super) async fn next(
        &mut self,
        ledger: &Ledger,
        target: RoomId,
        revision: u64,
    ) -> Result<Snapshot, Failure> {
        loop {
            tokio::select! {
                event = self.changes.recv() => match event {
                    Ok((room, version)) if room != target || version <= revision => continue,
                    Err(broadcast::error::RecvError::Closed) => return Err(UNAVAILABLE),
                    _ => (),
                },
                // タイムアウト後に確定した書き込みは、通知時の再読でまだ見えないことがある。
                _ = self.reconcile.tick() => {
                    if ledger.revision(target).await? <= revision {
                        continue;
                    }
                }
            }
            let room = ledger.read(target, None).await?;
            if room.revision > revision {
                return Ok(room);
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_active_member_must_have_an_owner() {
        let record = Member {
            owner: 0,
            resume_until: None,
            reason: None,
            permissions: Permissions {
                publish: false,
                subscribe: true,
            },
        };
        assert!(matches!(
            record.participation(Uuid::new_v4()),
            Err(Failure("INTERNAL_UNAVAILABLE"))
        ));
    }

    #[test]
    fn ended_members_cannot_retain_a_socket_or_recovery_deadline() {
        for (owner, resume_until) in [(2, None), (0, Some(60_000))] {
            let record = Member {
                owner,
                resume_until,
                reason: Some("left".into()),
                permissions: Permissions {
                    publish: true,
                    subscribe: false,
                },
            };
            assert!(matches!(
                record.participation(Uuid::new_v4()),
                Err(Failure("INTERNAL_UNAVAILABLE"))
            ));
        }
    }
}
