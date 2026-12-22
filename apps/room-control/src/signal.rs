use crate::{Failure, Service, now, room::Room, store::Target};
use axum::{
    extract::{
        State, WebSocketUpgrade,
        ws::{CloseFrame, Message, WebSocket},
    },
    http::HeaderMap,
    response::Response,
};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as B64};
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::time::{Duration, timeout};
use uuid::Uuid;

pub async fn upgrade(
    State(app): State<Service>,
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
struct Request<T> {
    r#type: String,
    op: String,
    request_id: String,
    body: T,
}
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Join {
    token: String,
    proof: String,
    #[serde(default)]
    cancel: Option<bool>,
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
                    && crate::id(&req.request_id).is_some()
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
        "type":"response", "op":req.op, "requestId":req.request_id,
        "status":"error", "error":{"code":e.0}
    });
    send(ws, reply).await;
    close(ws, 1008).await;
}
struct Session {
    target: Target,
    id: Uuid,
    socket: u64,
}
async fn admit(
    app: &Service,
    req: &Request<Join>,
    nonce: &str,
) -> Result<(Session, Room), Failure> {
    let body = &req.body;
    if body.cancel == Some(false) || body.token.len() > 8192 || body.proof.len() > 8192 {
        return Err(Failure("BAD_REQUEST"));
    }
    let (target, admission) = app.issuer.verify(
        &body.token,
        &body.proof,
        nonce,
        crate::id(&req.request_id).ok_or(Failure("BAD_REQUEST"))?,
        &app.credentials,
    )?;
    let (mut room, rev) = app.store.read(target).await?;
    let socket = rand::random_range(1..=u64::MAX);
    let result = room.join(&admission, socket, body.cancel.is_some());
    // NOT_FOUND でも、先に届いた取消を同じ取引で残さないと後着の Join が成立する。
    if result.is_ok() || matches!(result, Err(Failure("NOT_FOUND"))) {
        app.store.save(target, rev, &room).await?;
    }
    Ok((
        Session {
            target,
            id: result?,
            socket,
        },
        room,
    ))
}
async fn serve(ws: &mut WebSocket, app: &Service) {
    let nonce = B64.encode(rand::random::<[u8; 32]>());
    let challenge = json!({
        "type":"event","op":"session.challenge",
        "body":{"nonce":nonce,"audience":app.issuer.audience}
    });
    if !send(ws, challenge).await {
        return;
    }
    let Ok(Some(req)) = timeout(Duration::from_secs(10), receive::<Join>(ws, "session.join")).await
    else {
        return;
    };
    let (session, room) = match admit(app, &req, &nonce).await {
        Ok(v) => v,
        Err(e) => return error(ws, &req, e).await,
    };
    let id = session.id;
    let member = &room.members[&id];
    let members: Vec<_> = room
        .members
        .iter()
        .filter(|(_, m)| m.reason.is_none())
        .map(|(id, _)| id)
        .collect();
    let reply = json!({
        "type":"response","op":req.op,"requestId":req.request_id,"status":"ok",
        "body":{"memberId":id,"generation":0,"revision":room.revision}
    });
    let snapshot = json!({
        "type":"event","op":"session.snapshot",
        "body":{
            "revision":room.revision,"self":member.status(id),"permissions":member.permissions,
            "members":members,"publications":[],"subscriptions":[],
            "placement":"idle","connections":[],"routes":[]
        }
    });
    if send(ws, reply).await && send(ws, snapshot).await {
        while let Some(req) = receive::<crate::api::Empty>(ws, "session.leave").await {
            match session.leave(app).await {
                Ok((body, revision)) => {
                    let reply = json!({
                        "type":"response","op":req.op,"requestId":req.request_id,
                        "status":"ok","body":body,"revision":revision
                    });
                    send(ws, reply).await;
                    close(ws, 1000).await;
                    return;
                }
                Err(Failure("INTERNAL_UNAVAILABLE")) => {
                    let pending = json!({
                        "type":"response","op":req.op,"requestId":req.request_id,
                        "status":"pending","retryAfterMs":250
                    });
                    if !send(ws, pending).await {
                        break;
                    }
                }
                Err(e) => return error(ws, &req, e).await,
            }
        }
    }
    let service = app.clone();
    tokio::spawn(async move { session.disconnect(&service).await });
}
impl Session {
    async fn leave(&self, app: &Service) -> Result<(Value, u64), Failure> {
        let (mut state, rev) = app.store.read(self.target).await?;
        state.leave(self.id, self.socket)?;
        app.store.save(self.target, rev, &state).await?;
        Ok((state.members[&self.id].status(self.id), state.revision))
    }
    async fn disconnect(&self, app: &Service) {
        let lost = now();
        loop {
            if let Ok((mut room, rev)) = app.store.read(self.target).await {
                if room
                    .members
                    .get(&self.id)
                    .is_none_or(|m| m.owner != self.socket)
                {
                    return;
                }
                room.disconnect(self.id, self.socket, lost);
                if let Some(until) = room.members[&self.id].resume_until
                    && app.store.save(self.target, rev, &room).await.is_ok()
                {
                    tokio::time::sleep(Duration::from_millis(until.saturating_sub(now()))).await;
                    continue;
                }
            }
            tokio::time::sleep(Duration::from_millis(250)).await
        }
    }
}
