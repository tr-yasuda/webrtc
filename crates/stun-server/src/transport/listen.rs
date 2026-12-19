use std::{
    io,
    net::{IpAddr, SocketAddr, TcpListener, UdpSocket},
};

pub(crate) fn bind(listen: SocketAddr) -> io::Result<(UdpSocket, TcpListener)> {
    let ip = listen.ip().to_canonical();
    if ip.is_unspecified() || ip.is_multicast() {
        return Err(io::Error::new(
            io::ErrorKind::InvalidInput,
            "bind a specific unicast address",
        ));
    }
    if let IpAddr::V4(ip) = ip {
        // A subnet broadcast address can bind on Linux. Let the kernel check
        // the local route without SO_BROADCAST or sending a packet.
        let probe = UdpSocket::bind((ip, listen.port()))?;
        probe.connect(probe.local_addr()?)?;
    }

    bind_pair(listen, TcpListener::bind)
}

fn bind_pair(
    listen: SocketAddr,
    mut bind_tcp: impl FnMut(SocketAddr) -> io::Result<TcpListener>,
) -> io::Result<(UdpSocket, TcpListener)> {
    // Ephemeral ports are allocated independently for UDP and TCP.
    let mut retries = match listen.port() {
        0 => 0..31,
        _ => 0..0,
    };
    loop {
        let udp = UdpSocket::bind(listen)?;
        match bind_tcp(udp.local_addr()?) {
            Ok(tcp) => return Ok((udp, tcp)),
            Err(err) => match (err.kind(), retries.next()) {
                (io::ErrorKind::AddrInUse, Some(_)) => continue,
                _ => return Err(err),
            },
        }
    }
}

#[cfg(test)]
mod tests;
