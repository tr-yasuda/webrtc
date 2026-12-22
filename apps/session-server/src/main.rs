mod access;
mod failure;
mod grants;
mod membership;
mod ownership;
mod rooms;

use access::Credential;
use axum::Router;
use axum_server::tls_rustls::RustlsConfig;
use failure::Failure;
use serde::Deserialize;
use std::{
    net::SocketAddr,
    sync::Arc,
    time::{SystemTime, UNIX_EPOCH},
};
use uuid::Uuid;

fn id(value: &str) -> Option<Uuid> {
    let id = Uuid::parse_str(value).ok()?;
    (id.get_version_num() == 4
        && id.get_variant() == uuid::Variant::RFC4122
        && id.to_string() == value)
        .then_some(id)
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Config {
    app_origin: String,
    endpoint: String,
    origin: String,
    signal_url: String,
    audience: String,
    key: String,
    cert: String,
    signing_key: String,
    verification_key: String,
    credentials: Vec<Credential>,
}

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64
}
#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let cfg: Config = serde_json::from_reader(std::io::stdin().lock())?;
    let addr: SocketAddr = cfg
        .origin
        .strip_prefix("https://")
        .ok_or("HTTPS required")?
        .parse()?;
    if !addr.ip().is_loopback() {
        return Err("development server requires loopback".into());
    }
    let tls = RustlsConfig::from_pem(cfg.cert.into_bytes(), cfg.key.into_bytes()).await?;

    let (signer, verifier) = grants::keys(
        cfg.origin,
        cfg.audience,
        cfg.signal_url,
        &cfg.signing_key,
        &cfg.verification_key,
    )?;
    let options =
        etcd_client::ConnectOptions::new().with_timeout(std::time::Duration::from_secs(3));
    let db = etcd_client::Client::connect([cfg.endpoint], Some(options)).await?;

    let credentials = Arc::new(cfg.credentials);
    let owner = ownership::Owner::acquire(db).await?;
    let rooms = rooms::Rooms::new(owner.clone());
    let keep_alive = owner.maintain_lease();
    tokio::pin!(keep_alive);
    let lost_at = owner.previous_loss().await?;
    let membership = tokio::select! {
        result = &mut keep_alive => return result,
        result = membership::routes(credentials.clone(), cfg.app_origin, verifier, owner.clone(), lost_at)
            => result.map_err(|failure| failure.0)?,
    };
    owner.heartbeat().await?;
    let app = Router::new()
        .merge(rooms.routes(credentials.clone()))
        .merge(grants::routes(credentials.clone(), rooms, signer))
        .merge(membership);
    tokio::select! {
        result = keep_alive => result?,
        result = owner.record_heartbeats() => result?,
        result = axum_server::bind_rustls(addr, tls).serve(app.into_make_service()) => result?,
    }
    Ok(())
}
