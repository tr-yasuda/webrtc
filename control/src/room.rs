use serde::{Deserialize, Serialize};
use std::collections::{HashMap, HashSet};
use uuid::Uuid;

#[derive(Copy, Clone, Debug)]
pub struct Failure(pub &'static str);

#[derive(Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Permissions {
    pub publish: bool,
    pub subscribe: bool,
}

pub struct Admission {
    pub key: String,
    pub jti: String,
    pub permissions: Permissions,
}
#[derive(Serialize, Deserialize)]
pub struct Member {
    pub owner: u64,
    pub resume_until: Option<u64>,
    pub reason: Option<String>,
    pub permissions: Permissions,
}
#[derive(Default, Serialize, Deserialize)]
pub struct Room {
    pub version: u8,
    pub revision: u64,
    pub members: HashMap<Uuid, Member>,
    canceled: HashSet<String>,
    joins: HashMap<String, Uuid>,
    used: HashMap<String, String>,
}
impl Room {
    pub fn expire(&mut self, now: u64) -> bool {
        let before = self.revision;
        for member in self.members.values_mut() {
            if member.resume_until.is_some_and(|deadline| now >= deadline) {
                member.owner = 0;
                member.resume_until = None;
                member.reason = Some("recoveryExpired".into());
                self.revision += 1;
            }
        }
        before != self.revision
    }
    pub fn new() -> Self {
        Self {
            version: 1,
            ..Self::default()
        }
    }
    pub fn join(
        &mut self,
        request: &Admission,
        socket: u64,
        cancel: bool,
    ) -> Result<Uuid, Failure> {
        if self.canceled.contains(&request.key) {
            return Err(Failure("NOT_FOUND"));
        }
        if self
            .used
            .get(&request.jti)
            .is_some_and(|key| key != &request.key)
        {
            return Err(Failure("GRANT_INVALID"));
        }
        self.used.insert(request.jti.clone(), request.key.clone());
        if let Some(id) = self.joins.get(&request.key) {
            let m = self
                .members
                .get_mut(id)
                .ok_or(Failure("INTERNAL_UNAVAILABLE"))?;
            if m.reason.is_some() {
                return Err(Failure("MEMBER_ENDED"));
            }
            m.owner = socket;
            m.resume_until = None;
            return Ok(*id);
        }
        if cancel {
            self.canceled.insert(request.key.clone());
            return Err(Failure("NOT_FOUND"));
        }
        if self.members.values().filter(|m| m.reason.is_none()).count() >= 128 {
            return Err(Failure("CAPACITY_EXHAUSTED"));
        }
        let id = Uuid::new_v4();
        self.members.insert(
            id,
            Member {
                owner: socket,
                resume_until: None,
                reason: None,
                permissions: request.permissions.clone(),
            },
        );
        self.joins.insert(request.key.clone(), id);
        self.revision += 1;
        Ok(id)
    }
    pub fn disconnect(&mut self, id: Uuid, socket: u64, now: u64) {
        if let Some(m) = self.members.get_mut(&id)
            && m.owner == socket
            && m.resume_until.is_none()
        {
            m.resume_until = Some(now / 1000 * 1000 + 60000);
        }
    }
    pub fn leave(&mut self, id: Uuid, socket: u64) -> Result<(), Failure> {
        let m = self.members.get_mut(&id).ok_or(Failure("NOT_FOUND"))?;
        if m.owner != socket || m.resume_until.is_some() {
            return Err(Failure("STALE_GENERATION"));
        }
        m.owner = 0;
        m.reason = Some("left".into());
        self.revision += 1;
        Ok(())
    }
}
impl Member {
    pub fn status(&self, id: Uuid) -> serde_json::Value {
        use serde_json::json;
        match &self.reason {
            Some(reason) => json!({"memberId":id,"status":"ended","reason":reason,"generation":0}),
            None => {
                json!({"memberId":id,"status":"active","resumeUntil":self.resume_until,"generation":0})
            }
        }
    }
}

#[cfg(test)]
#[path = "conformance.rs"]
mod conformance;
