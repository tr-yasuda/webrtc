#![no_main]
use room_membership::{Command, Participation};
#[path = "../../packages/room-membership/src/sequence.rs"]
mod sequence;
libfuzzer_sys::fuzz_target!(|actions: &[u8]| sequence::check(actions));
