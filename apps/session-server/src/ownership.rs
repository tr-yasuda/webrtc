use crate::now;
use etcd_client::{Client, Compare, CompareOp, PutOptions, Txn, TxnOp};
use std::error::Error;
use tokio::time::{Duration, Instant, sleep, timeout};

const OWNER: &str = "/session-server/owner";
const HEARTBEAT: &str = "/session-server/heartbeat";
const TTL: i64 = 15;
const INTERVAL: Duration = Duration::from_secs(5);

#[derive(Clone)]
pub struct Owner {
    pub db: Client,
    lease: i64,
}

impl Owner {
    pub async fn acquire(mut db: Client) -> Result<Self, Box<dyn Error>> {
        let wait_until = Instant::now() + Duration::from_secs(20);
        loop {
            if Instant::now() >= wait_until {
                return Err("session-server already owns this ledger".into());
            }
            if !db.get(OWNER, None).await?.kvs().is_empty() {
                sleep(Duration::from_millis(250)).await;
                continue;
            }
            let lease = db.lease_grant(TTL, None).await?.id();
            let claim = Txn::new()
                .when([Compare::version(OWNER, CompareOp::Equal, 0)])
                .and_then([TxnOp::put(
                    OWNER,
                    "active",
                    Some(PutOptions::new().with_lease(lease)),
                )]);
            if db.txn(claim).await?.succeeded() {
                return Ok(Self { db, lease });
            }
        }
    }

    pub fn guard(&self) -> Compare {
        Compare::lease(OWNER, CompareOp::Equal, self.lease)
    }

    pub async fn previous_loss(&self) -> Result<u64, Box<dyn Error>> {
        let record = self.db.clone().get(HEARTBEAT, None).await?;
        let Some(last) = record.kvs().first() else {
            return Ok(now());
        };
        let lost_at = last
            .value_str()?
            .parse::<u64>()?
            .saturating_add(TTL as u64 * 1000);
        Ok(lost_at.min(now()))
    }

    pub async fn heartbeat(&self) -> Result<(), Box<dyn Error>> {
        let tx = Txn::new().when([self.guard()]).and_then([TxnOp::put(
            HEARTBEAT,
            now().to_string(),
            None,
        )]);
        if !self.db.clone().txn(tx).await?.succeeded() {
            return Err("lost session-server ownership".into());
        }
        Ok(())
    }

    pub async fn maintain_lease(&self) -> Result<(), Box<dyn Error>> {
        let (mut keeper, mut responses) = self.db.clone().lease_keep_alive(self.lease).await?;
        loop {
            sleep(INTERVAL).await;
            keeper.keep_alive().await?;
            let response = timeout(INTERVAL, responses.message())
                .await??
                .ok_or("session-server lease stream closed")?;
            if response.ttl() <= 0 {
                return Err("session-server lease expired".into());
            }
        }
    }

    pub async fn record_heartbeats(&self) -> Result<(), Box<dyn Error>> {
        loop {
            sleep(INTERVAL).await;
            self.heartbeat().await?;
        }
    }
}
