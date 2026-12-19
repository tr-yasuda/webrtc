use std::collections::BTreeSet;

use super::{ERROR_CODE, MAGIC_COOKIE, MAPPED_ADDRESS, UNKNOWN_ATTRIBUTES, XOR_MAPPED_ADDRESS};

pub(crate) struct BindingRequest {
    // RFC 5389 §12.2: classic clients use the cookie field as part of the transaction ID.
    pub transaction: [u8; 16],
    pub unknown_required: Vec<u16>,
}

impl BindingRequest {
    pub fn has_cookie(&self) -> bool {
        self.transaction[..4] == MAGIC_COOKIE
    }

    pub fn parse(message: &[u8]) -> Option<Self> {
        let (header, mut attrs) = message.split_at_checked(20)?;
        let length = u16::from_be_bytes([header[2], header[3]]);
        if header[..2] != [0, 1] || usize::from(length) != attrs.len() {
            return None;
        }

        let mut unknown_required = Vec::new();
        let mut seen = BTreeSet::new();
        while !attrs.is_empty() {
            let (attr, rest) = attrs.split_at_checked(4)?;
            let kind = u16::from_be_bytes([attr[0], attr[1]]);
            let len = usize::from(u16::from_be_bytes([attr[2], attr[3]]));
            attrs = rest.get(len.next_multiple_of(4)..)?;

            // RFC 8489 §§6.3, 18.3: known but unexpected attributes do not trigger 420.
            match kind {
                MAPPED_ADDRESS
                | ERROR_CODE
                | UNKNOWN_ATTRIBUTES
                | XOR_MAPPED_ADDRESS
                | 0x0006
                | 0x0008
                | 0x0014
                | 0x0015
                | 0x001c..=0x001e
                | 0x8000..=0xffff => continue,
                _ => {}
            }
            if seen.insert(kind) {
                unknown_required.push(kind);
            }
        }
        Some(Self {
            transaction: header[4..].try_into().ok()?,
            unknown_required,
        })
    }
}
