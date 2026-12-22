use proptest::prelude::*;
#[path = "support/sequence.rs"]
mod sequence;

proptest! {
    #[test]
    fn replay_never_replaces_a_member_or_reopens_a_terminal_attempt(actions in prop::collection::vec(any::<u8>(),1..129)){
        sequence::check(&actions)
    }
}
