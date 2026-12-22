use room_membership::{Command, Participation};
use uuid::Uuid;

pub fn check(actions: &[u8]) {
    let mut state = Participation::Pending;
    let mut first = None;
    for (i, action) in actions.iter().enumerate() {
        let socket = u64::from(action >> 4) + 1;
        let command = match action % 8 {
            0 | 1 | 2 => Command::Join {
                socket,
                candidate: Uuid::from_u128(i as u128 + 1),
            },
            3 => Command::Cancel { socket },
            4 => Command::Disconnect {
                socket,
                at: i as u64 * 1000,
            },
            5 => Command::Expire {
                now: i as u64 * 1000 + 60000,
            },
            _ => Command::Leave { socket },
        };
        let (next, _) = state.decide(command);
        if state == Participation::Canceled || state.reason().is_some() {
            assert_eq!(state, next);
        }
        if matches!(command, Command::Leave { .. } | Command::Disconnect { .. })
            && state.owner() != Some(socket)
        {
            assert_eq!(state, next);
        }
        if let Some(member) = next.member() {
            assert_eq!(*first.get_or_insert(member), member)
        }
        assert_eq!(next.member(), first);
        state = next;
    }
}
