use crate::{Failure, grants::Permissions, rooms::RoomId};
use etcd_client::{Client, Compare, CompareOp, GetOptions, Txn, TxnOp};
use room_membership::{EndReason, Participation};
use serde::{Deserialize, Serialize, de::DeserializeOwned};
use std::collections::BTreeMap;
use uuid::Uuid;

#[derive(Clone)]
pub(super) struct Ledger(pub(super) Client);

#[derive(Serialize, Deserialize)]
pub(super) struct Member {
    pub(super) owner: u64,
    pub(super) resume_until: Option<u64>,
    pub(super) reason: Option<String>,
    pub(super) permissions: Permissions,
}

#[derive(Serialize, Deserialize)]
pub(super) struct JoinRecord {
    pub(super) member: Option<Uuid>,
    pub(super) canceled: bool,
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
    version: i64,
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
            }) => Ok(Participation::Canceled),
            Some(JoinRecord {
                member: Some(id),
                canceled: false,
            }) => self.members.get(id).ok_or(UNAVAILABLE)?.participation(*id),
            _ => Err(UNAVAILABLE),
        }
    }
}

pub(super) struct Binding<'a> {
    pub(super) key: &'a str,
    pub(super) jti: &'a str,
}

const UNAVAILABLE: Failure = Failure("INTERNAL_UNAVAILABLE");

fn decode<T: DeserializeOwned>(bytes: &[u8]) -> Result<T, Failure> {
    serde_json::from_slice(bytes).map_err(|_| UNAVAILABLE)
}

fn put(key: String, value: impl Serialize) -> Result<TxnOp, Failure> {
    Ok(TxnOp::put(
        key,
        serde_json::to_vec(&value).map_err(|_| UNAVAILABLE)?,
        None,
    ))
}

impl Ledger {
    pub(super) async fn read(
        &self,
        target: RoomId,
        binding: Option<&Binding<'_>>,
    ) -> Result<Snapshot, Failure> {
        let prefix = target.prefix();
        let mut db = self.0.clone();
        let get = |path: &str, opts| TxnOp::get(format!("{prefix}{path}"), opts);
        let mut reads = vec![
            get("revision", None),
            get("members/", Some(GetOptions::new().with_prefix())),
        ];
        if let Some(binding) = binding {
            reads.push(get(&format!("joins/{}", binding.key), None));
            reads.push(get(&format!("grants/{}", binding.jti), None));
        }
        let txn = db
            .txn(Txn::new().and_then(reads))
            .await
            .map_err(|_| UNAVAILABLE)?;
        let results = txn.op_responses();
        let rows = |i: usize| match results.get(i) {
            Some(etcd_client::TxnOpResponse::Get(g)) => g.kvs(),
            _ => &[],
        };
        let meta = rows(0).first().ok_or(Failure("NOT_FOUND"))?;
        let mut members = BTreeMap::new();
        for row in rows(1) {
            let key = row.key_str().map_err(|_| UNAVAILABLE)?;
            let id = key
                .rsplit('/')
                .next()
                .and_then(crate::id)
                .ok_or(UNAVAILABLE)?;
            let member: Member = decode(row.value())?;
            member.participation(id)?;
            members.insert(id, member);
        }
        Ok(Snapshot {
            target,
            version: meta.mod_revision(),
            revision: decode(meta.value())?,
            members,
            join: rows(2).first().map(|r| decode(r.value())).transpose()?,
            grant: rows(3).first().map(|r| decode(r.value())).transpose()?,
        })
    }

    pub(super) async fn commit(
        &self,
        state: &Snapshot,
        changed: Option<Uuid>,
        binding: Option<(&Binding<'_>, JoinRecord)>,
    ) -> Result<(), Failure> {
        let prefix = state.target.prefix();
        let revision = format!("{prefix}revision");
        // 公開 revision が変わらない所有者の交代も、etcd の更新版で競合を検出する。
        let guard = Compare::mod_revision(revision.clone(), CompareOp::Equal, state.version);
        let mut writes = vec![put(revision, state.revision)?];
        if let Some(id) = changed {
            writes.push(put(
                format!("{prefix}members/{id}"),
                state.members.get(&id).ok_or(UNAVAILABLE)?,
            )?);
        }
        if let Some((binding, record)) = binding {
            writes.push(put(format!("{prefix}joins/{}", binding.key), record)?);
            writes.push(put(format!("{prefix}grants/{}", binding.jti), binding.key)?);
        }
        let tx = Txn::new().when([guard]).and_then(writes);
        let result = self.0.clone().txn(tx).await.map_err(|_| UNAVAILABLE)?;
        if !result.succeeded() {
            return Err(UNAVAILABLE);
        }
        Ok(())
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
