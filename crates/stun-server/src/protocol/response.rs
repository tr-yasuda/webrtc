use std::net::{IpAddr, SocketAddr};

use super::{
    ERROR_CODE, MAGIC_COOKIE, MAPPED_ADDRESS, SOFTWARE, UNKNOWN_ATTRIBUTES, XOR_MAPPED_ADDRESS,
};

pub(crate) enum BindingResponse<'a> {
    Mapped(SocketAddr),
    XorMapped(SocketAddr),
    UnknownAttributes(&'a [u16]),
}

impl BindingResponse<'_> {
    pub fn encode(&self, transaction: &[u8; 16], include_software: bool) -> Vec<u8> {
        let mut message = match self {
            Self::Mapped(peer) => mapped_response(transaction, *peer, MAPPED_ADDRESS, &[]),
            Self::XorMapped(peer) => {
                mapped_response(transaction, *peer, XOR_MAPPED_ADDRESS, transaction)
            }
            Self::UnknownAttributes(types) => {
                let error: &[u8] = if transaction[..4] == MAGIC_COOKIE {
                    b"\0\0\x04\x14Unknown Attribute"
                } else {
                    // RFC 3489 §11.2.9 counts the spaces in the reason phrase length.
                    b"\0\0\x04\x14Unknown Attribute   "
                };
                unknown_error(transaction, types, error)
            }
        };
        if include_software {
            let software = concat!("tr-yasuda/stun-server ", env!("CARGO_PKG_VERSION"));
            append_attribute(&mut message, SOFTWARE, software.as_bytes());
        }
        finish(message)
    }

    pub fn compact_error(&self, transaction: &[u8; 16]) -> Option<Vec<u8>> {
        let Self::UnknownAttributes(types) = self else {
            return None;
        };
        Some(finish(unknown_error(transaction, types, b"\0\0\x04\x14")))
    }
}

fn unknown_error(transaction: &[u8; 16], types: &[u16], error: &[u8]) -> Vec<u8> {
    let mut message = vec![1, 0x11, 0, 0];
    message.extend(transaction);
    append_attribute(&mut message, ERROR_CODE, error);
    let mut list: Vec<_> = types.iter().flat_map(|kind| kind.to_be_bytes()).collect();
    // RFC 3489 §11.2.10 pads an odd list inside the value with a repeated type.
    if transaction[..4] != MAGIC_COOKIE && !types.len().is_multiple_of(2) {
        list.extend(types[0].to_be_bytes());
    }
    append_attribute(&mut message, UNKNOWN_ATTRIBUTES, &list);
    message
}

fn mapped_response(transaction: &[u8; 16], peer: SocketAddr, kind: u16, mask: &[u8]) -> Vec<u8> {
    let mut message = vec![1, 1, 0, 0];
    message.extend(transaction);
    let mut value = vec![0, if peer.is_ipv4() { 1 } else { 2 }];
    value.extend(peer.port().to_be_bytes());
    match peer.ip() {
        IpAddr::V4(ip) => value.extend(ip.octets()),
        IpAddr::V6(ip) => value.extend(ip.octets()),
    }
    for (byte, key) in value[2..4].iter_mut().zip(mask) {
        *byte ^= key;
    }
    for (byte, key) in value[4..].iter_mut().zip(mask) {
        *byte ^= key;
    }
    append_attribute(&mut message, kind, &value);
    message
}

fn append_attribute(out: &mut Vec<u8>, kind: u16, value: &[u8]) {
    out.extend(kind.to_be_bytes());
    out.extend((value.len() as u16).to_be_bytes());
    out.extend(value);
    out.resize(out.len().next_multiple_of(4), 0);
}

fn finish(mut message: Vec<u8>) -> Vec<u8> {
    let len = (message.len() - 20) as u16;
    message[2..4].copy_from_slice(&len.to_be_bytes());
    message
}
