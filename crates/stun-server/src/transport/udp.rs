use std::{io, net::UdpSocket};
use stun_server::{BindingServer, Transport};

pub(crate) fn serve(server: BindingServer, udp: UdpSocket) -> io::Result<()> {
    let mut buf = [0; 65536];
    loop {
        let (size, peer) = udp.recv_from(&mut buf)?;
        if let Some(bytes) = server.reply(Transport::Udp, &buf[..size], peer)
            && let Err(err) = udp.send_to(&bytes, peer)
        {
            eprintln!("UDP send: {err}");
        }
    }
}
