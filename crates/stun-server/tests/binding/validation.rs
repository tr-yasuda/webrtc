use super::{REQUEST, answer, with_attributes};

#[test]
fn only_complete_binding_requests_get_responses() {
    for kind in [0x4001_u16, 0x8001, 0x0003, 0x0011, 0x0101, 0x0111] {
        let mut msg = *REQUEST;
        msg[..2].copy_from_slice(&kind.to_be_bytes());
        assert!(answer(&msg).is_none());
    }
    for n in 0..20 {
        assert!(answer(&REQUEST[..n]).is_none());
    }
    let mut extra = REQUEST.to_vec();
    extra.extend([0; 4]);
    assert!(answer(&extra).is_none());
    for attrs in [
        &[0x80, 1, 0, 1][..],
        &[0; 3],
        &[0x80, 1, 0, 1, 1],
        &[0x80, 1, 255, 255],
    ] {
        assert!(answer(&with_attributes(attrs)).is_none());
    }
}
