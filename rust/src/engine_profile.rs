//! Shared lifecycle and snapshot compatibility for the Corduit bridge.

use corduit::{CorduitError, api};
use parking_lot::Mutex;

static LIFECYCLE: Mutex<()> = Mutex::new(());

pub(crate) fn start() -> Result<(), CorduitError> {
    let _lifecycle = LIFECYCLE.lock();
    api::start_corduit()
}

pub(crate) fn change<T, E>(operation: impl FnOnce() -> Result<T, E>) -> Result<T, E> {
    let _lifecycle = LIFECYCLE.lock();
    operation().inspect(|_| crate::rule_index::invalidate())
}

pub(crate) fn test(json: String) -> Result<bool, CorduitError> {
    check_outbound_wire(&json)?;
    api::test_config(json)
}

pub(crate) fn initialize(json: String) -> Result<(), CorduitError> {
    check_outbound_wire(&json)?;
    api::initialize_corduit(json)
}

pub(crate) fn reload(json: String) -> Result<(), CorduitError> {
    check_outbound_wire(&json)?;
    api::reload_corduit(json)
}

/// A legacy `relay` snapshot may have used failover. Ordered chains stored
/// by ArcadiaPlus use `relay-chain`, which Corduit recognizes explicitly.
pub(crate) fn check_outbound_wire(json: &str) -> Result<(), CorduitError> {
    if !json.contains("\\u")
        && !json
            .as_bytes()
            .windows(7)
            .any(|word| word.eq_ignore_ascii_case(b"\"relay\""))
    {
        return Ok(());
    }
    #[derive(nextjson::NsonDeserialize)]
    struct Profile {
        outbounds: Vec<Outbound>,
    }
    #[derive(nextjson::NsonDeserialize)]
    struct Outbound {
        outbound_type: String,
    }
    let profile: Profile = nextjson::from_str(json.trim_start_matches('\u{feff}'))
        .map_err(|_| CorduitError::Config("Invalid outbound declarations".into()))?;
    if profile
        .outbounds
        .iter()
        .any(|outbound| outbound.outbound_type.eq_ignore_ascii_case("relay"))
    {
        return Err(CorduitError::Config(
            "Legacy relay snapshot is unsafe. Reopen the original profile to rebuild its relay chain".into(),
        ));
    }
    Ok(())
}

#[cfg(test)]
#[test]
fn legacy_relay_wire_is_rejected_even_in_restart_snapshots() {
    for spelling in ["relay", "ReLaY", r"rel\u0061y"] {
        let json = format!(r#"{{"outbounds":[{{"outbound_type":"{spelling}"}}]}}"#);
        assert!(check_outbound_wire(&json).is_err());
    }
    check_outbound_wire(r#"{"outbounds":[{"outbound_type":"relay-chain","tag":"relay"}]}"#)
        .unwrap();
    check_outbound_wire(r#"{"outbounds":[{"outbound_type":"wireguard","tag":"relay"}]}"#).unwrap();
}
