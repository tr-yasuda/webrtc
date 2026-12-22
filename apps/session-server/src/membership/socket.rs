use super::{
    Membership,
    join::{self, Join},
    leave::Leave,
};
use crate::Failure;
use axum::{
    extract::{
        State, WebSocketUpgrade,
        ws::{CloseFrame, Message, WebSocket},
    },
    http::HeaderMap,
    response::Response,
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde::{Deserialize, Deserializer, de::Error};
use serde_json::{Value, json};
use tokio::time::{Duration, timeout};
use uuid::Uuid;

pub(super) async fn upgrade(
    State(app): State<Membership>,
    headers: HeaderMap,
    ws: WebSocketUpgrade,
) -> Result<Response, Failure> {
    if headers.get("origin").and_then(|v| v.to_str().ok()) != Some(&app.app_origin) {
        return Err(Failure("FORBIDDEN"));
    }
    let ws = ws.protocols(["sfu.v1"]).max_message_size(1 << 20);
    if ws.selected_protocol().is_none() {
        return Err(Failure("BAD_REQUEST"));
    }
    Ok(ws.on_upgrade(move |mut ws| async move {
        serve(&mut ws, &app).await;
    }))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub(super) struct Request<T> {
    r#type: String,
    pub(super) op: String,
    #[serde(deserialize_with = "request_id")]
    pub(super) request_id: Uuid,
    pub(super) body: T,
}

fn request_id<'de, D: Deserializer<'de>>(input: D) -> Result<Uuid, D::Error> {
    let value = String::deserialize(input)?;
    crate::id(&value).ok_or_else(|| D::Error::custom("invalid requestId"))
}

async fn close(ws: &mut WebSocket, code: u16) {
    let _ = ws
        .send(Message::Close(Some(CloseFrame {
            code,
            reason: "".into(),
        })))
        .await;
}

async fn receive<T: serde::de::DeserializeOwned>(
    ws: &mut WebSocket,
    op: &str,
) -> Option<Request<T>> {
    loop {
        let code = match ws.recv().await? {
            Ok(Message::Text(s)) => {
                if let Ok(req) = serde_json::from_str::<Request<T>>(&s)
                    && req.r#type == "request"
                    && req.op == op
                {
                    return Some(req);
                }
                1002
            }
            Ok(Message::Ping(_) | Message::Pong(_)) => continue,
            Ok(Message::Binary(_)) => 1003,
            _ => return None,
        };
        close(ws, code).await;
        return None;
    }
}

async fn send(ws: &mut WebSocket, value: Value) -> bool {
    ws.send(Message::Text(value.to_string().into()))
        .await
        .is_ok()
}

async fn error<T>(ws: &mut WebSocket, req: &Request<T>, e: Failure) {
    let reply = json!({
        "type": "response", "op": req.op, "requestId": req.request_id,
        "status": "error", "error": {"code": e.0}
    });
    send(ws, reply).await;
    close(ws, 1008).await;
}

async fn serve(ws: &mut WebSocket, app: &Membership) {
    let nonce = B64.encode(rand::random::<[u8; 32]>());
    let challenge = json!({
        "type": "event", "op": "session.challenge",
        "body": {"nonce": nonce, "audience": app.verifier.audience}
    });
    if !send(ws, challenge).await {
        return;
    }
    let Ok(Some(req)) = timeout(Duration::from_secs(10), receive::<Join>(ws, "session.join")).await
    else {
        return;
    };
    let join::Joined {
        session,
        reply,
        snapshot,
    } = match join::handle(app, &req, &nonce).await {
        Ok(v) => v,
        Err(e) => return error(ws, &req, e).await,
    };
    if send(ws, reply).await && send(ws, snapshot).await {
        while let Some(req) = receive::<Leave>(ws, "session.leave").await {
            match session.leave(app, req.request_id).await {
                Ok(reply) => {
                    send(ws, reply).await;
                    close(ws, 1000).await;
                    return;
                }
                Err(Failure("INTERNAL_UNAVAILABLE")) => {
                    let pending = json!({
                        "type": "response", "op": req.op, "requestId": req.request_id,
                        "status": "pending", "retryAfterMs": 250
                    });
                    if !send(ws, pending).await {
                        break;
                    }
                }
                Err(e) => return error(ws, &req, e).await,
            }
        }
    }
    let membership = app.clone();
    tokio::spawn(async move { session.disconnect(&membership).await });
}
