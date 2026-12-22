#![no_main]
#[path = "../../packages/room-membership/tests/support/sequence.rs"]
mod sequence;
libfuzzer_sys::fuzz_target!(|actions: &[u8]| sequence::check(actions));
