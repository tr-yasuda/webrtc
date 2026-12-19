use std::net::SocketAddr;

use crate::protocol::{request::BindingRequest, response::BindingResponse};

#[derive(Clone, Copy)]
pub enum Transport {
    Udp,
    Tcp,
}

#[derive(Clone, Copy)]
pub struct BindingServer {
    pub include_software: bool,
}

impl BindingServer {
    pub fn reply(&self, transport: Transport, request: &[u8], peer: SocketAddr) -> Option<Vec<u8>> {
        let request = BindingRequest::parse(request)?;
        let has_cookie = request.has_cookie();
        if !has_cookie && matches!(transport, Transport::Tcp) {
            return None;
        }

        // RFC 3493 §3.7: a dual-stack socket can report an IPv4 peer as ::ffff:a.b.c.d.
        let peer = SocketAddr::new(peer.ip().to_canonical(), peer.port());
        let response = if !request.unknown_required.is_empty() {
            BindingResponse::UnknownAttributes(&request.unknown_required)
        } else if has_cookie {
            BindingResponse::XorMapped(peer)
        } else {
            BindingResponse::Mapped(peer)
        };

        let bytes = response.encode(&request.transaction, self.include_software);
        if matches!(transport, Transport::Tcp) {
            return Some(bytes);
        }

        // RFC 8489 §6.1: reserve IP and UDP headers when the path MTU is unknown.
        let limit = if peer.is_ipv4() { 548 } else { 1232 };
        if bytes.len() < limit {
            return Some(bytes);
        }

        // A 420 can omit its reason and SOFTWARE, never part of the unknown type list.
        let compact = response.compact_error(&request.transaction)?;
        (compact.len() < limit).then_some(compact)
    }
}
