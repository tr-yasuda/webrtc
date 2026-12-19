use super::{REQUEST, TIMEOUT, start};

#[test]
fn tcp_fragmented_and_pipelined_ipv6() {
    use std::{
        io::{Read, Write},
        net::TcpStream,
    };
    let (_server, addr) = start(&["[::1]:0"]);
    let mut stream = TcpStream::connect(addr).unwrap();
    stream.set_read_timeout(Some(TIMEOUT)).unwrap();
    let mut invalid = *REQUEST;
    invalid[4] = 0;
    stream.write_all(&invalid).unwrap();
    let mut first = REQUEST.to_vec();
    first[3] = 4;
    first.extend([0x80, 1, 0, 0]);
    stream.write_all(&first[..7]).unwrap();
    let mut second = *REQUEST;
    second[19] = 9;
    stream.write_all(&[&first[7..], &second].concat()).unwrap();
    for request in [&first[..], &second] {
        let mut header = [0; 20];
        stream.read_exact(&mut header).unwrap();
        assert_eq!(&header[..2], &[1, 1]);
        assert_eq!(&header[4..], &request[4..20]);
        let mut payload = vec![0; u16::from_be_bytes([header[2], header[3]]) as usize];
        stream.read_exact(&mut payload).unwrap();
        assert_eq!(&payload[..6], &[0, 32, 0, 20, 0, 2]);
        assert_eq!(
            u16::from_be_bytes([payload[6], payload[7]]) ^ 0x2112,
            stream.local_addr().unwrap().port()
        );
        assert_eq!(&payload[8..23], &request[4..19]);
        assert_eq!(payload[23], request[19] ^ 1);
    }
}

#[test]
fn tcp_connection_limit_preserves_existing_clients() {
    use std::{
        io::{ErrorKind, Read, Write},
        net::TcpStream,
    };
    let (_server, addr) = start(&["127.0.0.1:0", "--no-software"]);
    let mut clients = Vec::new();
    for _ in 0..128 {
        let mut client = TcpStream::connect(addr).unwrap();
        client.set_read_timeout(Some(TIMEOUT)).unwrap();
        client.write_all(REQUEST).unwrap();
        let mut response = [0; 32];
        client.read_exact(&mut response).unwrap();
        assert_eq!(&response[..2], &[1, 1]);
        clients.push(client);
    }
    let mut extra = TcpStream::connect(addr).unwrap();
    extra.set_read_timeout(Some(TIMEOUT)).unwrap();
    match extra.read(&mut [0]) {
        Ok(0) => (),
        Err(err) if err.kind() == ErrorKind::ConnectionReset => (),
        result => panic!("expected connection close: {result:?}"),
    }
    clients[0].write_all(REQUEST).unwrap();
    clients[0].read_exact(&mut [0; 32]).unwrap();
}
