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
use tokio::time::{Duration, Instant, sleep_until, timeout};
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
    use std::sync::atomic::Ordering::Relaxed;
    let previous = app
        .last_socket
        .try_update(Relaxed, Relaxed, |n| n.checked_add(1))
        .map_err(|_| Failure("INTERNAL_UNAVAILABLE"))?;
    Ok(ws.on_upgrade(move |mut ws| async move {
        serve(&mut ws, &app, previous + 1).await;
    }))
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields, rename_all = "camelCase")]
pub(super) struct Request<T> {
    r#type: String,
    pub(super) op: String,
    #[serde(deserialize_with = "request_id")]
    pub(super) request_id: Uuid,
    #[serde(
        deserialize_with = "crate::failure::object",
        bound(deserialize = "T: Deserialize<'de>")
    )]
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

struct Heartbeat {
    next_ping: Instant,
    pending: Option<([u8; 8], Instant)>,
}

impl Heartbeat {
    fn new() -> Self {
        Self {
            next_ping: Instant::now() + Duration::from_secs(15),
            pending: None,
        }
    }

    async fn receive(&mut self, ws: &mut WebSocket) -> Option<Message> {
        loop {
            let deadline = self.pending.map_or(self.next_ping, |(_, until)| until);
            tokio::select! {
                biased;
                _ = sleep_until(deadline) => {
                    if self.pending.is_some() {
                        return None;
                    }
                    let nonce = rand::random::<[u8;8]>();
                    self.pending = Some((nonce, Instant::now() + Duration::from_secs(10)));
                    self.next_ping = Instant::now() + Duration::from_secs(15);
                    timeout(Duration::from_secs(10), ws.send(Message::Ping(nonce.to_vec().into()))).await.ok()?.ok()?;
                }
                frame = ws.recv() => match frame?.ok()? {
                    Message::Pong(payload) => {
                        if self.pending.as_ref().is_some_and(|(value, _)| value == payload.as_ref()) {
                            self.pending = None;
                        }
                    }
                    Message::Ping(_) => (),
                    message => return Some(message),
                },
            }
        }
    }
}

async fn receive<T: serde::de::DeserializeOwned>(
    ws: &mut WebSocket,
    op: &str,
    heartbeat: &mut Heartbeat,
) -> Option<Request<T>> {
    let code = match heartbeat.receive(ws).await? {
        Message::Text(s) => {
            if s.trim_start().starts_with('{')
                && let Ok(req) = serde_json::from_str::<Request<T>>(&s)
                && req.r#type == "request"
                && req.op == op
            {
                return Some(req);
            }
            1002
        }
        Message::Binary(_) => 1003,
        _ => return None,
    };
    close(ws, code).await;
    None
}

async fn send(ws: &mut WebSocket, value: Value) -> bool {
    matches!(
        timeout(
            Duration::from_secs(10),
            ws.send(Message::Text(value.to_string().into()))
        )
        .await,
        Ok(Ok(()))
    )
}

async fn error<T>(ws: &mut WebSocket, req: &Request<T>, e: Failure) {
    let reply = json!({
        "type": "response", "op": req.op, "requestId": req.request_id,
        "status": "error", "error": {"code": e.0}
    });
    send(ws, reply).await;
    close(ws, 1008).await;
}

async fn serve(ws: &mut WebSocket, app: &Membership, socket: u64) {
    let nonce = B64.encode(rand::random::<[u8; 32]>());
    let challenge = json!({
        "type": "event", "op": "session.challenge",
        "body": {"nonce": nonce, "audience": app.verifier.audience}
    });
    if !send(ws, challenge).await {
        return;
    }
    let mut heartbeat = Heartbeat::new();
    let Ok(Some(req)) = timeout(
        Duration::from_secs(10),
        receive::<Join>(ws, "session.join", &mut heartbeat),
    )
    .await
    else {
        return;
    };
    let mut changes = app.ledger.subscribe();
    let join::Joined {
        session,
        reply,
        snapshot,
        mut revision,
    } = match join::handle(app, &req, &nonce, socket).await {
        Ok(v) => v,
        Err(e) => return error(ws, &req, e).await,
    };
    if send(ws, reply).await && send(ws, snapshot).await {
        loop {
            let req = tokio::select! {
                result = changes.next(&app.ledger, session.target, revision) => {
                    let Ok(room) = result else { break };
                    let Some(member) = room.members.get(&session.id) else { break };
                    if member.owner != session.socket {
                        continue;
                    }
                    if !send(ws, room.snapshot(session.id)).await {
                        break;
                    }
                    revision = room.revision;
                    continue;
                }
                request = receive::<Leave>(ws, "session.leave", &mut heartbeat) => {
                    let Some(request) = request else { break };
                    request
                }
            };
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn leave_requires_an_object_even_when_the_body_has_no_fields() {
        let mut request = json!({
            "type": "request", "op": "session.leave", "requestId": Uuid::new_v4(), "body": []
        });
        assert!(serde_json::from_value::<Request<Leave>>(request.clone()).is_err());
        request["body"] = json!({});
        assert!(serde_json::from_value::<Request<Leave>>(request).is_ok());
    }
}
