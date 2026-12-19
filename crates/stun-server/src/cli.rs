use std::{io, net::SocketAddr};
use stun_server::BindingServer;

pub(crate) fn parse(args: impl Iterator<Item = String>) -> io::Result<(SocketAddr, BindingServer)> {
    let mut addr = None;
    let mut server = BindingServer {
        include_software: true,
    };
    for arg in args {
        if arg == "--no-software" {
            server.include_software = false;
        } else if addr.is_none() {
            let parsed = arg
                .parse()
                .map_err(|_| io::Error::new(io::ErrorKind::InvalidInput, "expected IP:port"))?;
            addr = Some(parsed);
        } else {
            return Err(io::Error::new(
                io::ErrorKind::InvalidInput,
                "usage: stun-server [IP:port] [--no-software]",
            ));
        }
    }
    Ok((
        addr.unwrap_or_else(|| ([127, 0, 0, 1], 3478).into()),
        server,
    ))
}
