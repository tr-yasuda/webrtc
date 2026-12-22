use room_membership::{Command, EndReason, Outcome, Participation};
use serde::Deserialize;
use session_contract::{Counter, read_trace};
use std::{fs, process::Command as Process};
use uuid::Uuid;

#[derive(Deserialize)]
struct State {
    event: String,
    ledger: Ledger,
}
#[derive(Deserialize)]
struct Ledger {
    members: Counter,
    owner: Counter,
    offline: bool,
    ended: bool,
    canceled: bool,
}

#[test]
fn quint_join_session() {
    let directory = tempfile::tempdir().unwrap();
    let result = Process::new("pnpm")
        .current_dir("../../spec")
        .args(["run", "join-traces"])
        .arg(directory.path())
        .status()
        .unwrap();
    assert!(result.success());
    let mut count = 0;
    for file in fs::read_dir(directory.path()).unwrap() {
        let path = file.unwrap().path();
        let trace = read_trace::<State>(&fs::read(&path).unwrap()).unwrap();
        let mut attempt = Participation::Pending;
        let mut member = None;
        let mut owner = 1;
        for state in trace {
            let expected = state.ledger;
            let event = state.event.as_str();
            let command = match event {
                "start" | "check" => None,
                "join" => Some(Command::Join {
                    candidate: Uuid::new_v4(),
                    socket: 1,
                }),
                "retry" => {
                    owner = 2;
                    Some(Command::Join {
                        candidate: Uuid::new_v4(),
                        socket: 2,
                    })
                }
                "cancel" => {
                    owner = 2;
                    Some(Command::Cancel { socket: 2 })
                }
                "oldClose" => Some(Command::Disconnect {
                    socket: 1,
                    at: 1500,
                }),
                "oldLeave" => Some(Command::Leave { socket: 1 }),
                "leave" => Some(Command::Leave { socket: owner }),
                "expire" => Some(Command::Expire { now: 61000 }),
                _ => panic!("unknown action {event}"),
            };
            if let Some(command) = command {
                let (next, reply) = attempt.decide(command);
                if event == "oldLeave" {
                    assert_eq!(reply, Outcome::StaleOwner)
                }
                if expected.canceled {
                    assert_eq!(reply, Outcome::Canceled)
                }
                if expected.ended && event == "join" {
                    assert!(matches!(reply, Outcome::AlreadyEnded(_)))
                }
                attempt = next;
            }
            if let Some(id) = attempt.member() {
                assert_eq!(*member.get_or_insert(id), id)
            }
            assert_eq!(
                u64::from(attempt.member().is_some()),
                expected.members.value,
                "{path:?} {event}"
            );
            assert_eq!(
                attempt.owner().unwrap_or(0),
                expected.owner.value,
                "{path:?} {event}"
            );
            assert_eq!(attempt.deadline().is_some(), expected.offline);
            assert_eq!(attempt.reason().is_some(), expected.ended);
            assert_eq!(attempt == Participation::Canceled, expected.canceled);
        }
        count += 1;
    }
    assert_eq!(count, 8);
}
#[test]
fn earliest_disconnect_sets_the_deadline() {
    let (active, _) = Participation::Pending.decide(Command::Join {
        candidate: Uuid::new_v4(),
        socket: 1,
    });
    let (lost, _) = active.decide(Command::Disconnect {
        socket: 1,
        at: 1500,
    });
    let (duplicate, _) = lost.decide(Command::Disconnect {
        socket: 1,
        at: 10000,
    });
    assert_eq!(duplicate.deadline(), Some(61000));
    assert_eq!(duplicate.decide(Command::Expire { now: 60999 }).0, lost);
    assert_eq!(
        duplicate.decide(Command::Expire { now: 61000 }).0.reason(),
        Some(EndReason::RecoveryExpired)
    );
}
