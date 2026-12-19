use super::{REQUEST, TIMEOUT, launch, start};
use std::net::UdpSocket;

#[test]
fn rejects_non_unicast_listener() {
    for addr in ["0.0.0.0:0", "[::]:0", "255.255.255.255:0"] {
        let (mut child, line) = launch(&[addr]);
        assert!(line.is_empty());
        assert!(!child.0.wait().unwrap().success());
    }
}

#[test]
fn software_can_be_disabled() {
    let (_server, addr) = start(&["127.0.0.1:0", "--no-software"]);
    let socket = UdpSocket::bind("127.0.0.1:0").unwrap();
    socket.set_read_timeout(Some(TIMEOUT)).unwrap();
    socket.send_to(REQUEST, addr).unwrap();
    assert_eq!(socket.recv(&mut [0; 128]).unwrap(), 32);
}

#[test]
fn occupied_tcp_port_does_not_start_a_udp_only_server() {
    let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
    let addr = listener.local_addr().unwrap();
    let (mut child, line) = launch(&[&addr.to_string()]);
    assert!(line.is_empty());
    assert!(!child.0.wait().unwrap().success());
    UdpSocket::bind(addr).unwrap();
}

#[cfg(target_os = "linux")]
#[test]
fn rejects_loopback_directed_broadcast() {
    let (mut child, line) = launch(&["127.255.255.255:0"]);
    assert!(line.is_empty());
    assert!(!child.0.wait().unwrap().success());
}
