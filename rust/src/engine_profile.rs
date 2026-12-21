//! Adapts ArcadiaPlus snapshots to the published Corduit profile APIs.

use corduit::engine::rule_provider::{RuleProvider, RuleProviderType};
use corduit::{
    api,
    engine::config::{Config, OutboundType},
};
use nextjson::{DecodeSlot, FormatDecoder, Map, NsonDeserialize, Token, Value};
use parking_lot::Mutex;

// Hold across both calls needed to initialize a native profile. The staged
// engine must never be started by a concurrent ArcadiaPlus lifecycle call.
pub(crate) static LIFECYCLE: Mutex<()> = Mutex::new(());

pub(crate) fn start() -> Result<(), corduit::CorduitError> {
    let _lifecycle = LIFECYCLE.lock();
    api::start_corduit()
}

pub(crate) fn stop() -> Result<(), corduit::CorduitError> {
    let _lifecycle = LIFECYCLE.lock();
    api::stop_corduit()
}

pub(crate) fn test(json: String) -> Result<bool, String> {
    match native_profile(&json)? {
        Some(profile) => {
            let profile = Config::import_json(&profile).map_err(|error| error.to_string())?;
            // Flutter supplies verified local provider copies. Check their
            // contents here as the FFI validator does for ordinary profiles.
            for provider in profile.rule_providers {
                if provider.provider_type == RuleProviderType::File {
                    RuleProvider::new(provider)
                        .load()
                        .map_err(|error| error.to_string())?;
                }
            }
            Ok(true)
        }
        None => api::test_config(json).map_err(|error| error.to_string()),
    }
}

pub(crate) fn initialize(json: String) -> Result<(), String> {
    let native = native_profile(&json)?;
    let _lifecycle = LIFECYCLE.lock();
    let Some(native) = native else {
        return api::initialize_corduit(json).map_err(|error| error.to_string());
    };
    Config::import_json(&native).map_err(|error| error.to_string())?;

    // Corduit 0.4.8 can reload native profiles while stopped. Its only public
    // initialize-without-starting API takes the older FFI format. Create a
    // stopped engine with the same listener and TUN settings, then install the
    // real profile before selectors are restored or listeners can be opened.
    let mut staged: corduit::CorduitConfig =
        nextjson::from_str(json.trim_start_matches('\u{feff}'))
            .map_err(|_| "Invalid engine configuration".to_string())?;
    staged.outbounds = ["DIRECT", "REJECT"]
        .map(|tag| corduit::OutboundConfig {
            outbound_type: tag.to_ascii_lowercase(),
            tag: tag.into(),
            server: None,
            port: None,
            options: "{}".into(),
        })
        .into();
    staged.rules = vec![corduit::RuleConfig {
        rule_type: "match".into(),
        payload: String::new(),
        outbound: "REJECT".into(),
        process_name: None,
        no_resolve: false,
        rules: Vec::new(),
    }];
    staged.dns.persist = None;
    let staged = nextjson::to_string(&staged).map_err(|error| error.to_string())?;
    api::initialize_corduit(staged).map_err(|error| error.to_string())?;
    if let Err(error) = api::reload_config_from_yaml(native) {
        if let Err(cleanup) = api::stop_corduit() {
            return Err(format!("{error}. Staged engine cleanup failed: {cleanup}"));
        }
        return Err(error);
    }
    Ok(())
}

pub(crate) fn reload(json: String) -> Result<(), String> {
    let native = native_profile(&json)?;
    let _lifecycle = LIFECYCLE.lock();
    match native {
        Some(profile) => api::reload_config_from_yaml(profile),
        None => api::reload_corduit(json).map_err(|error| error.to_string()),
    }
}

const NATIVE_OUTBOUND_NAMES: &[&str] = &[
    "ikev2",
    "ike",
    "ipsec",
    "ipsec-ikev2",
    "sstp",
    "tailscale",
    "ts",
    "easytier",
    "et",
    "shadowtls",
    "shadow-tls",
];

fn requires_native(kind: &str) -> bool {
    NATIVE_OUTBOUND_NAMES
        .iter()
        .any(|name| kind.eq_ignore_ascii_case(name))
}

fn native_profile(json: &str) -> Result<Option<String>, String> {
    crate::api::check_outbound_wire(json).map_err(|error| error.to_string())?;
    // Check quoted strings before allocating a full JSON tree on the FFI path.
    if !json.contains("\\u") && !json.split('"').any(requires_native) {
        return Ok(None);
    }
    if json.len() > 16 * 1024 * 1024 {
        return Err("Engine profile exceeds 16 MiB".into());
    }
    let UniqueJson(Value::Object(mut profile)) =
        nextjson::from_str(json.trim_start_matches('\u{feff}'))
            .map_err(|_| "Invalid engine JSON or duplicate field".to_string())?
    else {
        return Err("Expected an engine profile object".into());
    };
    let needs_native = profile
        .get("outbounds")
        .and_then(Value::as_array)
        .is_some_and(|outbounds| {
            outbounds.iter().any(|outbound| {
                outbound
                    .as_object()
                    .and_then(|fields| fields.get("outbound_type"))
                    .and_then(Value::as_str)
                    .is_some_and(requires_native)
            })
        });
    if !needs_native {
        return Ok(None);
    }
    for (section, type_field) in [
        ("inbounds", "inbound_type"),
        ("outbounds", "outbound_type"),
        ("rules", "rule_type"),
    ] {
        let Some(Value::Array(entries)) = profile.get_mut(section) else {
            return Err(format!("Expected an array for {section}"));
        };
        for entry in entries {
            let Value::Object(fields) = entry else {
                return Err(format!("Invalid {section} entry"));
            };
            let Some(Value::String(kind)) = fields.remove(type_field) else {
                return Err(format!("Missing {type_field} in {section}"));
            };
            let lower = kind.to_ascii_lowercase();
            let kind = match type_field {
                "outbound_type" if lower == "relay-chain" => "relay".to_owned(),
                "rule_type" => lower.replace('_', "-"),
                _ => lower,
            };
            let outbound = (type_field == "outbound_type")
                .then(|| OutboundType::parse(&kind))
                .flatten();
            if fields.insert("type".into(), Value::String(kind)).is_some() {
                return Err(format!("Conflicting type fields in {section}"));
            }
            if type_field == "rule_type" {
                continue;
            }
            let Some(Value::String(raw)) = fields.remove("options") else {
                return Err(format!("Missing JSON options in {section}"));
            };
            if raw.trim().is_empty() {
                continue;
            }
            let UniqueJson(Value::Object(options)) = nextjson::from_str(&raw)
                .map_err(|_| format!("Invalid JSON options in {section}"))?
            else {
                return Err(format!("Expected an options object in {section}"));
            };
            for (name, mut value) in options {
                // Accept aliases already written into snapshots by previous
                // ArcadiaPlus versions before passing options to Corduit.
                let name = match (outbound, name.as_str()) {
                    (Some(OutboundType::Tailscale), "advertiseExitNode") => {
                        "advertise-exit-node".into()
                    }
                    (Some(OutboundType::Tailscale), "pre-shared-key") => "preshared-key".into(),
                    (Some(OutboundType::Tailscale), "publicKey") => "peer-public-key".into(),
                    (Some(OutboundType::ShadowTls), "version") if value.as_u64() == Some(3) => {
                        value = Value::from("3");
                        name
                    }
                    (Some(OutboundType::Socks5), "udp") if value.as_bool() == Some(true) => {
                        continue;
                    }
                    (Some(OutboundType::Socks5), "tls") if value.as_bool() == Some(false) => {
                        continue;
                    }
                    (Some(OutboundType::Vless), "client-fingerprint") => "fingerprint".into(),
                    _ => name,
                };
                if matches!(name.as_str(), "type" | "tag" | "port")
                    || (type_field == "outbound_type" && name == "server")
                    || (type_field == "inbound_type" && name == "listen")
                    || fields.insert(name, value).is_some()
                {
                    return Err(format!("Reserved option in {section}"));
                }
            }
        }
    }
    // Optional FFI DNS fields are serialized as null. The native schema
    // applies defaults to these fields when absent.
    if let Some(Value::Object(dns)) = profile.get_mut("dns") {
        for name in [
            "fallback_filter",
            "fake_ip_range",
            "fake_ip_ttl",
            "use_hosts",
            "cache_size",
            "query_budget_ms",
            "max_ttl_cap",
            "negative_ttl_cap",
            "stale_window_secs",
        ] {
            if dns.get(name).is_some_and(Value::is_null) {
                dns.remove(name);
            }
        }
        if let Some(Value::Object(filter)) = dns.get_mut("fallback_filter") {
            for name in ["geoip", "geoip_code"] {
                if filter.get(name).is_some_and(Value::is_null) {
                    filter.remove(name);
                }
            }
        }
    }
    nextjson::to_string(&Value::Object(profile))
        .map(Some)
        .map_err(|error| error.to_string())
}

// Preserve Corduit's duplicate-key rejection when reshaping serialized options.
struct UniqueJson(Value);

impl<'de> NsonDeserialize<'de> for UniqueJson {
    fn nextdecode_into<D: FormatDecoder<'de>>(
        decoder: &mut D,
        out: &mut DecodeSlot<Self>,
    ) -> Result<(), D::Error> {
        let value = match decoder.peek_token()? {
            Token::BeginObject => {
                decoder.begin_object()?;
                let mut fields = Map::new();
                while let Some(key) = decoder.object_key()? {
                    let Self(value) = Self::nextdecode(decoder)?;
                    if fields.insert(key.into_owned(), value).is_some() {
                        return Err(nextjson::Error::custom("duplicate JSON field").into());
                    }
                    if !decoder.object_entry_sep()? {
                        break;
                    }
                }
                decoder.end_object()?;
                Value::Object(fields)
            }
            Token::BeginArray => {
                decoder.begin_array()?;
                let mut items = Vec::new();
                while decoder.array_has_more()? {
                    items.push(Self::nextdecode(decoder)?.0);
                    if !decoder.array_entry_sep()? {
                        break;
                    }
                }
                decoder.end_array()?;
                Value::Array(items)
            }
            _ => Value::nextdecode(decoder)?,
        };
        out.write(Self(value));
        Ok(())
    }
}
