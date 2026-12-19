mod cli;
mod transport;

use std::{env, io, thread};

fn main() -> io::Result<()> {
    let (listen, server) = cli::parse(env::args().skip(1))?;
    let (udp, tcp) = transport::listen::bind(listen)?;
    let addr = udp.local_addr()?;
    thread::Builder::new().spawn(move || transport::tcp::serve(server, tcp))?;
    println!("{addr}");
    transport::udp::serve(server, udp)
}
