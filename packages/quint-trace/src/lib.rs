use serde::{Deserialize, de::DeserializeOwned};

#[derive(Deserialize)]
struct Trace<T> {
    #[serde(rename = "#meta")]
    meta: Meta,
    states: Vec<T>,
}
#[derive(Deserialize)]
struct Meta {
    status: String,
}

pub fn read_trace<T: DeserializeOwned>(bytes: &[u8]) -> Result<Vec<T>, String> {
    let trace: Trace<T> = serde_json::from_slice(bytes).map_err(|e| e.to_string())?;
    if trace.meta.status != "passed" || trace.states.is_empty() {
        return Err("expected a passing, non-empty Quint test trace".into());
    }
    Ok(trace.states)
}

#[derive(Deserialize, Debug, PartialEq)]
pub struct Counter {
    #[serde(rename = "#bigint", deserialize_with = "parse_counter")]
    pub value: u64,
}
fn parse_counter<'de, D: serde::Deserializer<'de>>(d: D) -> Result<u64, D::Error> {
    let value = String::deserialize(d)?;
    let n = value.parse::<u64>().map_err(serde::de::Error::custom)?;
    if n > 9_007_199_254_740_991 || value != n.to_string() {
        return Err(serde::de::Error::custom("invalid wire counter"));
    }
    Ok(n)
}

#[cfg(test)]
mod tests {
    use super::*;
    use proptest::prelude::*;
    use serde_json::json;
    proptest! {
        #[test]
        fn wire_counter_matches_schema(n in any::<i64>()){
            let value=serde_json::from_value::<Counter>(json!({"#bigint":n.to_string()}));
            prop_assert_eq!(value.is_ok(),(0..=9_007_199_254_740_991).contains(&n));
        }
    }
    #[test]
    fn rejected_or_empty_traces_are_not_evidence() {
        for (status, states) in [("failed", vec![1]), ("passed", vec![])] {
            let document = json!({"#meta":{"status":status},"states":states});
            assert!(read_trace::<u8>(document.to_string().as_bytes()).is_err())
        }
    }
}
