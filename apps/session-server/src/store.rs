use crate::{
    Failure,
    session::{JoinRecord, Member},
};
use etcd_client::{Client, Compare, CompareOp, GetOptions, Txn, TxnOp};
use serde::{Serialize, de::DeserializeOwned};
use std::collections::BTreeMap;
use uuid::Uuid;

#[derive(Clone)]
pub struct Store(pub Client);
#[derive(Clone, Copy)]
pub struct Target {
    pub tenant: Uuid,
    pub room: Uuid,
}

impl Target {
    fn prefix(self) -> String {
        format!("/v1/{}/rooms/{}/", self.tenant, self.room)
    }
}

pub struct Snapshot {
    target: Target,
    version: i64,
    pub revision: u64,
    pub members: BTreeMap<Uuid, Member>,
    pub join: Option<JoinRecord>,
    pub grant: Option<String>,
}

pub struct Binding<'a> {
    pub key: &'a str,
    pub jti: &'a str,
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

impl Store {
    pub async fn create(&self, tenant: Uuid, key: Uuid) -> Result<Uuid, Failure> {
        let index = format!("/v1/{tenant}/create/{key}");
        let room = Uuid::new_v4();
        let prefix = Target { tenant, room }.prefix();
        let tx = Txn::new()
            .when([Compare::version(index.clone(), CompareOp::Equal, 0)])
            .and_then([
                put(index.clone(), room)?,
                put(format!("{prefix}revision"), 0)?,
            ]);
        let mut db = self.0.clone();
        if db.txn(tx).await.map_err(|_| UNAVAILABLE)?.succeeded() {
            return Ok(room);
        }
        let rows = db.get(index, None).await.map_err(|_| UNAVAILABLE)?;
        decode(rows.kvs().first().ok_or(UNAVAILABLE)?.value())
    }

    pub async fn read(
        &self,
        target: Target,
        binding: Option<&Binding<'_>>,
    ) -> Result<Snapshot, Failure> {
        let prefix = target.prefix();
        let mut db = self.0.clone();
        let get = |path: &str, opts| TxnOp::get(format!("{prefix}{path}"), opts);
        let mut reads = vec![
            get("revision", None),
            get("members/", Some(GetOptions::new().with_prefix())),
        ];
        if let Some(b) = binding {
            reads.push(get(&format!("joins/{}", b.key), None));
            reads.push(get(&format!("grants/{}", b.jti), None));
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
            members.insert(id, decode(row.value())?);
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

    pub async fn commit(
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
            )?)
        }
        if let Some((b, record)) = binding {
            writes.push(put(format!("{prefix}joins/{}", b.key), record)?);
            writes.push(put(format!("{prefix}grants/{}", b.jti), b.key)?)
        }
        let tx = Txn::new().when([guard]).and_then(writes);
        if !self
            .0
            .clone()
            .txn(tx)
            .await
            .map_err(|_| UNAVAILABLE)?
            .succeeded()
        {
            return Err(UNAVAILABLE);
        }
        Ok(())
    }
}
