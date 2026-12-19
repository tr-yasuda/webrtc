mod session;

use std::{net::TcpListener, sync::Arc, thread, time::Duration};
use stun_server::BindingServer;

pub(crate) fn serve(server: BindingServer, listener: TcpListener) {
    const MAX_CONNECTIONS: usize = 128;
    let sessions = Arc::new(());
    let mut outage = std::sync::Once::new();
    loop {
        let stream = match listener.accept() {
            Ok((stream, _)) => stream,
            Err(error) => {
                outage.call_once(|| eprintln!("TCP accept failed, retrying: {error}"));
                thread::sleep(Duration::from_millis(100));
                continue;
            }
        };
        outage = std::sync::Once::new();
        // Only this loop creates slots. Its own reference is not a client.
        let active = Arc::strong_count(&sessions) - 1;
        if active == MAX_CONNECTIONS {
            continue;
        }
        let slot = Arc::clone(&sessions);
        if let Err(err) = thread::Builder::new().spawn(move || {
            let _slot = slot;
            let _ = session::run(server, stream);
        }) {
            eprintln!("TCP worker: {err}");
        }
    }
}
