use std::{
    io::{self, Read, Write},
    net::TcpStream,
    time::Duration,
};
use stun_server::{BindingServer, Transport};

pub(super) fn run(server: BindingServer, mut stream: TcpStream) -> io::Result<()> {
    let peer = stream.peer_addr()?;
    let timeout = Some(Duration::from_secs(120));
    stream.set_read_timeout(timeout)?;
    stream.set_write_timeout(timeout)?;
    let mut frame = vec![0; 20];
    loop {
        stream.read_exact(&mut frame[..20])?;
        let len = u16::from_be_bytes([frame[2], frame[3]]);
        frame.resize(20 + usize::from(len), 0);
        stream.read_exact(&mut frame[20..])?;
        if let Some(bytes) = server.reply(Transport::Tcp, &frame, peer) {
            stream.write_all(&bytes)?;
        }
    }
}
