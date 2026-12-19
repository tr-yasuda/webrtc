use super::{REQUEST, SERVER, answer, with_attributes};
use stun_server::Transport;

#[test]
fn lists_only_unknown_required_attributes() {
    let ignored = [0x80, 0xff, 0, 1, 1, 2, 3, 4, 0, 6, 0, 0];
    assert_eq!(answer(&with_attributes(&ignored)), answer(REQUEST));
    let mut attrs = ignored.to_vec();
    attrs.extend([0, 3, 0, 0, 0x7f, 0xff, 0, 0, 0, 2, 0, 0]);
    let error = answer(&with_attributes(&attrs)).unwrap();
    assert_eq!(&error[..2], &[1, 17]);
    assert_eq!(&error[4..20], &REQUEST[4..]);
    assert_eq!(&error[20..28], &[0, 9, 0, 21, 0, 0, 4, 20]);
    assert_eq!(&error[48..60], &[0, 10, 0, 6, 0, 3, 127, 255, 0, 2, 0, 0]);
}

#[test]
fn udp_error_respects_mtu_without_truncating_the_unknown_list() {
    const FULL_OVERHEAD: u16 = 20 + 28 + 4 + 32;
    const COMPACT_OVERHEAD: u16 = 20 + 8 + 4;

    fn unknowns(count: u16) -> Vec<u8> {
        let attrs: Vec<_> = (0x4000..0x4000 + count)
            .flat_map(|kind| {
                let [hi, lo] = kind.to_be_bytes();
                [hi, lo, 0, 0]
            })
            .collect();
        with_attributes(&attrs)
    }
    for (peer, limit) in [("192.0.2.1:1", 548), ("[2001:db8::1]:1", 1232)] {
        let peer = peer.parse().unwrap();
        let first_compact_count = (limit - FULL_OVERHEAD) / 2;
        let full = SERVER
            .reply(Transport::Udp, &unknowns(first_compact_count - 2), peer)
            .unwrap();
        assert_eq!(full.len(), usize::from(limit - 4));
        let compact = SERVER
            .reply(Transport::Udp, &unknowns(first_compact_count), peer)
            .unwrap();
        assert!(compact.len() < usize::from(limit));
        let max_count = (limit - 4 - COMPACT_OVERHEAD) / 2;
        let max = SERVER
            .reply(Transport::Udp, &unknowns(max_count), peer)
            .unwrap();
        assert_eq!(max.len(), usize::from(limit - 4));
        assert_eq!(&max[28..30], &[0, 10]);
        let oversized = unknowns(max_count + 1);
        assert!(SERVER.reply(Transport::Udp, &oversized, peer).is_none());
        assert!(
            SERVER
                .reply(Transport::Tcp, &oversized, peer)
                .unwrap()
                .len()
                > usize::from(limit)
        );
    }
    let repeated = with_attributes(&[0, 3, 0, 0].repeat(300));
    assert_eq!(answer(&repeated), answer(&with_attributes(&[0, 3, 0, 0])));
}

#[test]
fn classic_error_includes_alignment_in_the_attribute_lengths() {
    let mut request = with_attributes(&[0, 3, 0, 4, 0, 0, 0, 0]);
    request[4..8].copy_from_slice(b"old!");
    let error = answer(&request).unwrap();
    assert_eq!(&error[4..20], &request[4..20]);
    assert_eq!(&error[20..28], &[0, 9, 0, 24, 0, 0, 4, 20]);
    assert_eq!(&error[28..48], b"Unknown Attribute   ");
    assert_eq!(&error[48..56], &[0, 10, 0, 4, 0, 3, 0, 3]);

    request.extend([0, 2, 0, 0]);
    request[3] = 12;
    let even = answer(&request).unwrap();
    assert_eq!(&even[48..56], &[0, 10, 0, 4, 0, 3, 0, 2]);
}
