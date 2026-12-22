use crate::room::{Failure, Room};
use etcd_client::{Client, Compare, CompareOp, Txn, TxnOp};
use uuid::Uuid;

const UNAVAILABLE: Failure = Failure("INTERNAL_UNAVAILABLE");
#[derive(Clone)]
pub struct Store(pub Client);
#[derive(Clone, Copy)]
pub struct Target {
    pub tenant: Uuid,
    pub room: Uuid,
}
impl Target {
    fn key(self) -> String {
        format!("/v1/{}/rooms/{}", self.tenant, self.room)
    }
}
impl Store {
    pub async fn create(&self, tenant: Uuid, key: Uuid) -> Result<Uuid, Failure> {
        let mut client = self.0.clone();
        let index = format!("/v1/{tenant}/create/{key}");
        let room = Uuid::new_v4();
        let path = Target { tenant, room }.key();
        let initial = serde_json::to_vec(&Room::new()).map_err(|_| UNAVAILABLE)?;
        let txn = Txn::new()
            .when([
                Compare::version(index.clone(), CompareOp::Equal, 0),
                Compare::version(path.clone(), CompareOp::Equal, 0),
            ])
            .and_then([
                TxnOp::put(index.clone(), room.to_string(), None),
                TxnOp::put(path, initial, None),
            ]);
        if client.txn(txn).await.map_err(|_| UNAVAILABLE)?.succeeded() {
            return Ok(room);
        }
        let value = client.get(index, None).await.map_err(|_| UNAVAILABLE)?;
        let id = value
            .kvs()
            .first()
            .ok_or(UNAVAILABLE)?
            .value_str()
            .map_err(|_| UNAVAILABLE)?;
        id.parse().map_err(|_| UNAVAILABLE)
    }

    pub async fn read(&self, target: Target) -> Result<(Room, i64), Failure> {
        let response = self
            .0
            .clone()
            .get(target.key(), None)
            .await
            .map_err(|_| UNAVAILABLE)?;
        let kv = response.kvs().first().ok_or(Failure("NOT_FOUND"))?;
        let mut room: Room = serde_json::from_slice(kv.value()).map_err(|_| UNAVAILABLE)?;
        if room.version != 1 {
            return Err(UNAVAILABLE);
        }
        if room.expire(crate::now()) {
            let revision = self.save(target, kv.mod_revision(), &room).await?;
            return Ok((room, revision));
        }
        Ok((room, kv.mod_revision()))
    }
    pub async fn save(&self, target: Target, revision: i64, room: &Room) -> Result<i64, Failure> {
        let path = target.key();
        let value = serde_json::to_vec(room).map_err(|_| UNAVAILABLE)?;
        let txn = Txn::new()
            .when([Compare::mod_revision(
                path.clone(),
                CompareOp::Equal,
                revision,
            )])
            .and_then([TxnOp::put(path, value, None)]);
        let response = self.0.clone().txn(txn).await.map_err(|_| UNAVAILABLE)?;
        if !response.succeeded() {
            return Err(UNAVAILABLE);
        }
        Ok(response.header().ok_or(UNAVAILABLE)?.revision())
    }
}
