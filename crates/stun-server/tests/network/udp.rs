use super::{REQUEST, TIMEOUT, start};
use std::net::UdpSocket;

#[test]
fn udp_binding() {
    let (_server, addr) = start(&["127.0.0.1:0"]);
    let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
    socket.set_read_timeout(Some(TIMEOUT)).unwrap();
    socket.send_to(&REQUEST[..19], addr).unwrap();
    socket.send_to(REQUEST, addr).unwrap();
    let mut buf = [0; 128];
    let (n, source) = socket.recv_from(&mut buf).unwrap();
    assert_eq!(source, addr);
    assert_eq!(&buf[32..34], &[0x80, 0x22]);
    assert_eq!(&buf[..4], &[1, 1, 0, (n - 20) as u8]);
    assert_eq!(&buf[4..20], &REQUEST[4..]);
    assert_eq!(&buf[20..26], &[0, 32, 0, 8, 0, 1]);
    assert_eq!(
        u16::from_be_bytes([buf[26], buf[27]]) ^ 0x2112,
        socket.local_addr().unwrap().port()
    );
    assert_eq!(&buf[28..32], &[0x5e, 0x12, 0xa4, 0x43]);
    socket.send_to(REQUEST, addr).unwrap();
    let mut retry = [0; 128];
    assert_eq!(socket.recv_from(&mut retry).unwrap(), (n, source));
    assert_eq!(retry, buf);
}
