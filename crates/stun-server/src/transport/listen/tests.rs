use super::bind_pair;
use std::{io, net::TcpListener};

#[test]
fn automatic_port_retries_tcp_conflict() {
    let mut first = true;
    let (udp, tcp) = bind_pair(([127, 0, 0, 1], 0).into(), |addr| {
        if first {
            first = false;
            return Err(io::ErrorKind::AddrInUse.into());
        }
        TcpListener::bind(addr)
    })
    .unwrap();
    assert_eq!(udp.local_addr().unwrap(), tcp.local_addr().unwrap());
}

#[test]
fn automatic_port_retries_are_bounded_and_only_for_conflicts() {
    for (error, expected_attempts) in [
        (io::ErrorKind::AddrInUse, 32),
        (io::ErrorKind::PermissionDenied, 1),
    ] {
        let mut attempts = 0;
        let result = bind_pair(([127, 0, 0, 1], 0).into(), |_| {
            attempts += 1;
            Err(error.into())
        });
        assert_eq!(result.unwrap_err().kind(), error);
        assert_eq!(attempts, expected_attempts);
    }
}
