use super::{REQUEST, SERVER, answer, with_attributes};
use proptest::prelude::*;
use std::net::SocketAddr;
use stun_server::Transport;

#[test]
fn rfc5769_mapped_addresses() {
    let v4 = answer(REQUEST).unwrap();
    assert_eq!(
        &v4[20..32],
        &[0, 32, 0, 8, 0, 1, 0xa1, 0x47, 0xe1, 0x12, 0xa6, 0x43]
    );
    let peer: SocketAddr = "[2001:db8:1234:5678:11:2233:4455:6677]:32853"
        .parse()
        .unwrap();
    let v6 = SERVER.reply(Transport::Udp, REQUEST, peer).unwrap();
    assert_eq!(
        &v6[20..44],
        &[
            0, 32, 0, 20, 0, 2, 0xa1, 0x47, 0x01, 0x13, 0xa9, 0xfa, 0xa5, 0xd3, 0xf1, 0x79, 0xbc,
            0x25, 0xf4, 0xb5, 0xbe, 0xd2, 0xb9, 0xd9
        ]
    );
}

#[test]
fn classic_udp_preserves_128_bit_id_and_uses_mapped_address() {
    let mut classic = *REQUEST;
    classic[4..8].copy_from_slice(b"old!");
    let response = answer(&classic).unwrap();
    assert_eq!(&response[4..20], &classic[4..]);
    assert_eq!(
        &response[20..32],
        &[0, 1, 0, 8, 0, 1, 0x80, 0x55, 192, 0, 2, 1]
    );
}

proptest! {
    #[test]
    fn reflects_source_and_transaction(
        id in any::<[u8; 12]>(),
        ip in any::<u128>(),
        port in any::<u16>(),
        padding in any::<[u8; 3]>(),
    ) {
        let mut msg = with_attributes(&[0x80, 0xff, 0, 1, 0, padding[0], padding[1], padding[2]]);
        msg[8..20].copy_from_slice(&id);
        let ipv6 = std::net::Ipv6Addr::from(ip);
        prop_assume!(ipv6.to_ipv4_mapped().is_none());
        let peer = SocketAddr::new(ipv6.into(), port);
        let response = SERVER.reply(Transport::Udp, &msg, peer).unwrap();
        prop_assert_eq!(&response[8..20], &id);
        prop_assert_eq!(u16::from_be_bytes([response[26], response[27]]) ^ 0x2112, port);
        let encoded = u128::from_be_bytes(response[28..44].try_into().unwrap());
        let transaction = u128::from_be_bytes(msg[4..20].try_into().unwrap());
        prop_assert_eq!(encoded ^ transaction, ip);
    }
}

#[test]
fn ipv4_mapped_peer_uses_ipv4_address_and_udp_limit() {
    let mapped = "[::ffff:192.0.2.1]:32853".parse().unwrap();
    for transport in [Transport::Udp, Transport::Tcp] {
        assert_eq!(SERVER.reply(transport, REQUEST, mapped), answer(REQUEST));
    }

    let attrs: Vec<_> = (0x4000u16..0x4101)
        .flat_map(|kind| [kind.to_be_bytes(), [0, 0]].concat())
        .collect();
    let large = with_attributes(&attrs);
    assert!(SERVER.reply(Transport::Udp, &large, mapped).is_none());
    assert!(SERVER.reply(Transport::Tcp, &large, mapped).is_some());
}
