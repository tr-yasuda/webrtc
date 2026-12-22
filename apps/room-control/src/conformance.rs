use super::*;
use serde_json::Value;
use std::{env, fs, path::PathBuf, process::Command};

#[test]
fn replay_join_session() {
    let generated;
    let traces = if let Some(path) = env::var_os("JOIN_TRACES") {
        PathBuf::from(path)
    } else {
        generated = tempfile::tempdir().unwrap();
        let status = Command::new("bash")
            .current_dir("../../spec")
            .arg("scripts/join-traces.sh")
            .arg(generated.path())
            .status()
            .unwrap();
        assert!(
            status.success(),
            "run moon run spec:install before cargo test"
        );
        generated.path().to_owned()
    };
    let mut count = 0;
    for entry in fs::read_dir(traces).unwrap() {
        let path = entry.unwrap().path();
        let trace: Value = serde_json::from_slice(&fs::read(&path).unwrap()).unwrap();
        assert_eq!(trace["#meta"]["status"], "passed");
        let mut room = Room::new();
        let mut member = None;
        let mut socket = 1;
        let mut canceling = false;
        let request = Admission {
            key: "request".into(),
            jti: "grant".into(),
            permissions: Permissions {
                publish: true,
                subscribe: true,
            },
        };
        for state in trace["states"].as_array().unwrap() {
            let expected = &state["ledger"];
            let event = state["event"].as_str().unwrap();
            match event {
                "start" | "check" => (),
                "join" | "retry" => {
                    if event == "retry" {
                        socket = 2;
                    }
                    let result = room.join(&request, socket, canceling && event == "retry");
                    if expected["ended"] == true {
                        assert!(matches!(result, Err(Failure("MEMBER_ENDED"))));
                    } else if expected["canceled"] == true {
                        assert!(matches!(result, Err(Failure("NOT_FOUND"))));
                    } else {
                        let id = result.unwrap();
                        assert_eq!(*member.get_or_insert(id), id);
                    }
                }
                "cancel" => {
                    canceling = true;
                    if member.is_none() {
                        assert!(matches!(
                            room.join(&request, 2, true),
                            Err(Failure("NOT_FOUND"))
                        ));
                    }
                }
                "oldClose" => room.disconnect(member.unwrap(), 1, 1000),
                "leave" => room.leave(member.unwrap(), socket).unwrap(),
                _ => panic!("unknown event: {event}"),
            }
            let current = member.map(|id| &room.members[&id]);
            assert_eq!(
                room.members.len().to_string(),
                expected["members"]["#bigint"],
                "{path:?} {event}"
            );
            assert_eq!(room.canceled.contains(&request.key), expected["canceled"]);
            assert_eq!(
                current.is_some_and(|m| m.reason.is_some()),
                expected["ended"]
            );
            assert_eq!(
                current.is_some_and(|m| m.resume_until.is_some()),
                expected["offline"]
            );
            assert_eq!(
                current.map_or(0, |m| m.owner).to_string(),
                expected["owner"]["#bigint"]
            );
        }
        count += 1;
    }
    assert!(count >= 6);
}

#[test]
fn expiry_does_not_move_on_duplicate_disconnect() {
    let mut room = Room::new();
    let request = Admission {
        key: "first".into(),
        jti: "one".into(),
        permissions: Permissions {
            publish: false,
            subscribe: false,
        },
    };
    let id = room.join(&request, 1, false).unwrap();
    room.disconnect(id, 1, 1500);
    room.disconnect(id, 1, 10000);
    assert_eq!(room.members[&id].resume_until, Some(61000));
    assert!(!room.expire(60999));
    assert!(room.expire(61000));
    assert_eq!(room.members[&id].reason.as_deref(), Some("recoveryExpired"));
    assert!(matches!(
        room.join(&request, 2, false),
        Err(Failure("MEMBER_ENDED"))
    ));
}

#[test]
fn grant_cannot_create_another_member() {
    let mut room = Room::new();
    let mut request = Admission {
        key: "first".into(),
        jti: "one".into(),
        permissions: Permissions {
            publish: false,
            subscribe: false,
        },
    };
    room.join(&request, 1, false).unwrap();
    request.key = "second".into();
    assert!(matches!(
        room.join(&request, 2, false),
        Err(Failure("GRANT_INVALID"))
    ));
    assert_eq!(room.members.len(), 1);
}
