mod api;
mod auth;
mod session;
mod signal;
mod store;
use axum::routing::{get, post};
use axum::{
    Json, Router,
    http::StatusCode,
    response::{IntoResponse, Response},
};
use axum_server::tls_rustls::RustlsConfig;
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde::Deserialize;
use serde_json::json;
use session::Failure;
use sha2::{Digest, Sha256};
use std::{
    net::SocketAddr,
    sync::Arc,
    time::{SystemTime, UNIX_EPOCH},
};
use uuid::Uuid;

#[derive(Clone)]
struct Service {
    app_origin: String,
    store: store::Store,
    issuer: Arc<auth::Issuer>,
    credentials: Arc<Vec<Credential>>,
}
fn id(value: &str) -> Option<Uuid> {
    let id = Uuid::parse_str(value).ok()?;
    (id.get_version_num() == 4
        && id.get_variant() == uuid::Variant::RFC4122
        && id.to_string() == value)
        .then_some(id)
}

#[derive(Deserialize)]
struct Credential {
    id: Uuid,
    tenant: Uuid,
    digest: String,
    expires: u64,
    operations: Vec<String>,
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
impl IntoResponse for Failure {
    fn into_response(self) -> Response {
        let status = match self.0 {
            "NOT_FOUND" => StatusCode::NOT_FOUND,
            "UNAUTHENTICATED" => StatusCode::UNAUTHORIZED,
            "FORBIDDEN" => StatusCode::FORBIDDEN,
            "INTERNAL_UNAVAILABLE" => StatusCode::SERVICE_UNAVAILABLE,
            _ => StatusCode::BAD_REQUEST,
        };
        let mut response = (status, Json(json!({"error":{"code":self.0}}))).into_response();
        if status == StatusCode::UNAUTHORIZED {
            response.headers_mut().insert(
                axum::http::header::WWW_AUTHENTICATE,
                axum::http::HeaderValue::from_static("Bearer"),
            );
        }
        response
    }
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
    let issuer = auth::Issuer {
        origin: cfg.origin,
        audience: cfg.audience,
        signal_url: cfg.signal_url,
        signing: jsonwebtoken::EncodingKey::from_ec_pem(cfg.signing_key.as_bytes())?,
        verifying: jsonwebtoken::DecodingKey::from_ec_pem(cfg.verification_key.as_bytes())?,
        kid: B64.encode(Sha256::digest(cfg.verification_key.as_bytes())),
    };
    let options =
        etcd_client::ConnectOptions::new().with_timeout(std::time::Duration::from_secs(3));
    let db = etcd_client::Client::connect([cfg.endpoint], Some(options)).await?;
    let service = Service {
        app_origin: cfg.app_origin,
        store: store::Store(db),
        issuer: Arc::new(issuer),
        credentials: Arc::new(cfg.credentials),
    };
    let app = Router::new()
        .route("/v1/rooms", post(api::create))
        .route("/v1/rooms/{room}/grants", post(api::grant))
        .route("/v1/rooms/{room}/members/{member}", get(api::member))
        .route("/v1/signal", get(signal::upgrade))
        .with_state(service);
    axum_server::bind_rustls(addr, tls)
        .serve(app.into_make_service())
        .await?;
    Ok(())
}
