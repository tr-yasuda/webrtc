mod address;
mod attributes;
mod validation;

use stun_server::{BindingServer, Transport};

const SERVER: BindingServer = BindingServer {
    include_software: true,
};
const REQUEST: &[u8; 20] =
    b"\0\x01\0\0\x21\x12\xa4\x42\xb7\xe7\xa7\x01\xbc\x34\xd6\x86\xfa\x87\xdf\xae";

fn answer(request: &[u8]) -> Option<Vec<u8>> {
    SERVER.reply(Transport::Udp, request, "192.0.2.1:32853".parse().unwrap())
}

fn with_attributes(attrs: &[u8]) -> Vec<u8> {
    let mut msg = REQUEST.to_vec();
    msg[2..4].copy_from_slice(&(attrs.len() as u16).to_be_bytes());
    msg.extend(attrs);
    msg
}
