use uuid::Uuid;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum EndReason {
    Left,
    RecoveryExpired,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Participation {
    Pending,
    Canceled,
    Active {
        member: Uuid,
        owner: u64,
        deadline: Option<u64>,
    },
    Ended {
        member: Uuid,
        reason: EndReason,
    },
}
#[derive(Debug, Clone, Copy)]
pub enum Command {
    Join { candidate: Uuid, socket: u64 },
    Cancel { socket: u64 },
    Disconnect { socket: u64, at: u64 },
    Leave { socket: u64 },
    Expire { now: u64 },
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Outcome {
    Admitted(Uuid),
    Canceled,
    StaleOwner,
    Ended(EndReason),
    AlreadyEnded(EndReason),
    Disconnected,
    Unchanged,
}

impl Participation {
    pub fn member(self) -> Option<Uuid> {
        match self {
            Self::Active { member, .. } | Self::Ended { member, .. } => Some(member),
            _ => None,
        }
    }
    pub fn owner(self) -> Option<u64> {
        match self {
            Self::Active { owner, .. } => Some(owner),
            _ => None,
        }
    }
    pub fn deadline(self) -> Option<u64> {
        match self {
            Self::Active { deadline, .. } => deadline,
            _ => None,
        }
    }
    pub fn reason(self) -> Option<EndReason> {
        match self {
            Self::Ended { reason, .. } => Some(reason),
            _ => None,
        }
    }
    pub fn decide(self, command: Command) -> (Self, Outcome) {
        use Command::*;
        use Participation::*;
        match (self, command) {
            (Canceled, _) => (self, Outcome::Canceled),
            (Ended { reason, .. }, _) => (self, Outcome::AlreadyEnded(reason)),
            (Active { owner, .. }, Join { socket, .. } | Cancel { socket }) if socket < owner => {
                (self, Outcome::StaleOwner)
            }
            (
                Active {
                    member, deadline, ..
                },
                Cancel { socket },
            ) => (
                Active {
                    member,
                    owner: socket,
                    deadline,
                },
                Outcome::Admitted(member),
            ),
            (Pending, Cancel { .. }) => (Canceled, Outcome::Canceled),
            (
                Pending,
                Join {
                    candidate: member,
                    socket: owner,
                },
            )
            | (Active { member, .. }, Join { socket: owner, .. }) => (
                Active {
                    member,
                    owner,
                    deadline: None,
                },
                Outcome::Admitted(member),
            ),
            (
                Active {
                    member,
                    owner,
                    deadline: None,
                },
                Disconnect { socket, at },
            ) if owner == socket => (
                Active {
                    member,
                    owner,
                    deadline: Some((at / 1000 * 1000).saturating_add(60000)),
                },
                Outcome::Disconnected,
            ),
            (Active { member, owner, .. }, Leave { socket }) if owner == socket => (
                Ended {
                    member,
                    reason: EndReason::Left,
                },
                Outcome::Ended(EndReason::Left),
            ),
            (
                Active {
                    member,
                    deadline: Some(until),
                    ..
                },
                Expire { now },
            ) if now >= until => (
                Ended {
                    member,
                    reason: EndReason::RecoveryExpired,
                },
                Outcome::Ended(EndReason::RecoveryExpired),
            ),
            (_, Leave { .. } | Disconnect { .. }) => (self, Outcome::StaleOwner),
            (_, Expire { .. }) => (self, Outcome::Unchanged),
        }
    }
}

#[cfg(test)]
mod sequence;
#[cfg(test)]
mod traces;

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;
    proptest! {
        #[test]
        fn replay_never_replaces_a_member_or_reopens_a_terminal_attempt(actions in prop::collection::vec(any::<u8>(),1..129)){
            sequence::check(&actions)
        }
    }

    #[test]
    fn exit_lookup_preserves_the_deadline_until_leave_commits() {
        let member = Uuid::new_v4();
        let lost = Participation::Active {
            member,
            owner: 1,
            deadline: Some(61000),
        };
        let (lookup, _) = lost.decide(Command::Cancel { socket: 2 });
        assert_eq!(lookup.deadline(), Some(61000));
        assert_eq!(
            lookup.decide(Command::Leave { socket: 2 }).0.reason(),
            Some(EndReason::Left)
        );
        assert_eq!(
            lookup.decide(Command::Expire { now: 61000 }).0.reason(),
            Some(EndReason::RecoveryExpired)
        );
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
}
