//! Android strict DNS. The stopped dashboard uses a private resolver without
//! listeners. Root netfilter redirects local DNS to one ephemeral UDP/TCP pair.
use corduit::{CorduitError, dns::DnsServer, engine::config::DnsConfig};
use core::net::Ipv4Addr;
use nextjson::{NsonDeserialize, Value};
use parking_lot::Mutex;

#[derive(NsonDeserialize)]
struct Profile {
    dns: Value,
}

pub(crate) fn section(json: &str) -> Result<Value, CorduitError> {
    nextjson::from_str::<Profile>(json)
        .map(|profile| profile.dns)
        .map_err(|_| CorduitError::Dns("Missing effective DNS settings".into()))
}

struct Listener {
    dns: Value,
    server: DnsServer,
}

static ACTIVE: Mutex<Option<Listener>> = Mutex::new(None);

fn validate(config: &DnsConfig) -> Result<(), CorduitError> {
    use corduit::dns::Upstream;
    let mut upstreams = config
        .nameservers
        .iter()
        .chain(&config.fallback)
        .chain(config.nameserver_policy.values().flatten());
    // The engine can fall back to system bootstrap when it cannot construct
    // any literal forwarders. Check with the engine's own parser before use.
    let encrypted = |value: &String, literal: bool| {
        Upstream::parse(value).is_ok_and(|server| {
            server.protocol().is_encrypted() && (!literal || server.is_literal())
        })
    };
    if !config.enable
        || config.nameservers.is_empty()
        || config.default_nameserver.is_empty()
        || config.nameserver_policy.values().any(Vec::is_empty)
        || !config.default_nameserver.iter().all(|s| encrypted(s, true))
        || !upstreams.all(|s| encrypted(s, false))
    {
        return Err(CorduitError::Dns(
            "Android DNS requires encrypted upstreams and bootstrap".into(),
        ));
    }
    Ok(())
}

pub(crate) fn probe_addresses(host: &str, dns_json: &str) -> Option<String> {
    use corduit::dns::engine_resolver::EngineResolver;
    let config: DnsConfig = nextjson::from_str(dns_json).ok()?;
    validate(&config).ok()?;
    let resolver = EngineResolver::from_settings(config.resolver_settings())?;
    let addresses = resolver.resolve(host, 443).ok()?;
    let ips: Vec<_> = addresses.iter().map(|a| a.ip().to_string()).collect();
    (!ips.is_empty()).then(|| ips.join(","))
}

fn bind(dns: Value) -> Result<Listener, CorduitError> {
    let config: DnsConfig = nextjson::from_value(dns.clone())
        .map_err(|_| CorduitError::Dns("Invalid effective DNS settings".into()))?;
    validate(&config)?;
    let resolver = corduit::dns::engine_resolver::client_resolver(config.resolver_settings())
        .map_err(CorduitError::Dns)?;
    let server = DnsServer::start(resolver, (Ipv4Addr::LOCALHOST, 0).into())
        .map_err(|e| CorduitError::Dns(e.to_string()))?;
    Ok(Listener { dns, server })
}

pub(crate) fn start() -> Result<u16, CorduitError> {
    let mut active = ACTIVE.lock();
    if active.is_none() {
        *active = Some(bind(crate::vpn_resume::current_dns()?)?);
    }
    match active.as_ref().unwrap().server.bound() {
        [udp, tcp] if udp == tcp && udp.ip().is_loopback() && udp.port() >= 1024 => Ok(udp.port()),
        _ => {
            active.take();
            Err(CorduitError::Dns(
                "DNS transports did not share a loopback port".into(),
            ))
        }
    }
}

// A live resolver is immutable. Rule and mode updates can keep the same pair,
// but do not acknowledge a profile whose split DNS policy would be stale.
pub(crate) fn check_reload(json: &str) -> Result<(), CorduitError> {
    if let Some(listener) = ACTIVE.lock().as_ref()
        && section(json)? != listener.dns
    {
        return Err(CorduitError::Dns(
            "Reconnect Root capture to change DNS settings".into(),
        ));
    }
    Ok(())
}

pub(crate) fn stop() {
    ACTIVE.lock().take();
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::engine_profile::NETWORK_TEST_LOCK;

    #[test]
    fn stopped_probe_honors_hosts_and_rejects_plaintext_before_lookup() {
        let _guard = NETWORK_TEST_LOCK.lock();
        let config = r#"{"enable":true,"nameservers":["tls://127.0.0.1:1#resolver.test"],"default_nameserver":["tls://127.0.0.1:1#resolver.test"],"hosts":{"checkip.com":"192.0.2.11"}}"#;
        assert_eq!(
            probe_addresses("checkip.com", config).as_deref(),
            Some("192.0.2.11")
        );
        let plain = config.replace("tls://127.0.0.1:1#resolver.test", "192.168.1.1");
        assert_eq!(probe_addresses("checkip.com", &plain), None);
        for invalid in ["tls://resolver.test", "https://", "tls://127.0.0.1:0"] {
            let bad = config.replace("tls://127.0.0.1:1#resolver.test", invalid);
            assert_eq!(probe_addresses("checkip.com", &bad), None);
        }
    }

    #[test]
    fn root_dns_rejects_plaintext_and_shares_a_bound_port() {
        let _guard = NETWORK_TEST_LOCK.lock();
        let profile = r#"{"rules":[],"dns":{"enable":true,"nameservers":["tls://127.0.0.1:1#resolver.test"],"default_nameserver":["tls://127.0.0.1:1#resolver.test"],"nameserver_policy":{"+.private.test":["tls://127.0.0.1:1#blocked.invalid"]}}}"#;
        let plain = profile.replace("tls://127.0.0.1:1#blocked.invalid", "192.168.1.1");
        assert!(bind(section(&plain).unwrap()).is_err());
        crate::vpn_resume::configuration(profile.into());
        let port = start().unwrap();
        assert_eq!(start().unwrap(), port);
        assert!(check_reload(profile).is_ok());
        assert!(check_reload(&plain).is_err());
        assert!(std::net::TcpStream::connect((Ipv4Addr::LOCALHOST, port)).is_ok());
        stop();
        assert!(check_reload(&plain).is_ok());
    }
}
