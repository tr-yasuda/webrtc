#![no_main]
use libfuzzer_sys::fuzz_target;
use session_contract::Counter;

fuzz_target!(|value: &str| {
    let actual = serde_json::from_value::<Counter>(serde_json::json!({"#bigint":value}));
    let valid = !value.is_empty()
        && value.bytes().all(|c| c.is_ascii_digit())
        && (value == "0" || !value.starts_with('0'))
        && (value.len() < 16 || (value.len() == 16 && value <= "9007199254740991"));
    assert_eq!(actual.is_ok(), valid);
});
