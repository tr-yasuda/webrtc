#![no_main]

use libfuzzer_sys::fuzz_target;
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr};
use stun_server::{BindingServer, Transport};
const SERVER: BindingServer = BindingServer {
    include_software: true,
};

fuzz_target!(|data: &[u8]| {
    for peer in [
        SocketAddr::from((Ipv4Addr::new(192, 0, 2, 1), 32853)),
        SocketAddr::from((Ipv6Addr::LOCALHOST, 32853)),
    ] {
        for transport in [Transport::Udp, Transport::Tcp] {
            if let Some(response) = SERVER.reply(transport, data, peer) {
                if matches!(transport, Transport::Udp) {
                    assert!(response.len() < if peer.is_ipv4() { 548 } else { 1232 });
                }
                assert_eq!(&response[4..20], &data[4..20]);
                assert_eq!(response.len() % 4, 0);
                let len = u16::from_be_bytes([response[2], response[3]]);
                assert_eq!(usize::from(len) + 20, response.len());
            }
        }
    }
});
