mod cli;
mod tcp;
mod udp;

use std::{
    io::{BufRead, BufReader},
    net::SocketAddr,
    process::{Child, Command, Stdio},
    sync::mpsc,
    thread,
    time::Duration,
};

const REQUEST: &[u8; 20] = b"\0\x01\0\0\x21\x12\xa4\x42abcdefghijkl";
const TIMEOUT: Duration = Duration::from_secs(3);

struct Server(Child);

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

fn launch(args: &[&str]) -> (Server, String) {
    let mut server = Server(
        Command::new(env!("CARGO_BIN_EXE_stun-server"))
            .args(args)
            .stdout(Stdio::piped())
            .spawn()
            .unwrap(),
    );
    let stdout = server.0.stdout.take().unwrap();
    let (tx, rx) = mpsc::channel();
    thread::spawn(move || {
        let mut line = String::new();
        let result = BufReader::new(stdout).read_line(&mut line).map(|_| line);
        let _ = tx.send(result);
    });
    let line = rx
        .recv_timeout(TIMEOUT)
        .expect("server startup timed out")
        .unwrap();
    (server, line)
}

fn start(args: &[&str]) -> (Server, SocketAddr) {
    let (server, line) = launch(args);
    (server, line.trim().parse().unwrap())
}
