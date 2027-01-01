use corduit::dns::engine_resolver::{self, EngineDnsSettings};
use rust_lib_arcadiaplus::clock::MonotonicInstant;
use std::io::Read;
use std::net::TcpListener;
use tzcraft::Duration;

const PROBE_HOST: &str = "example.com";

#[test]
fn closed_split_dns_reaches_neither_the_default_nor_forced_fallback() {
    use recurse_x::{Name, RrType};
    let sentinel = TcpListener::bind("127.0.0.1:0").unwrap();
    sentinel.set_nonblocking(true).unwrap();
    let trap = format!("tls://{}#public.test", sentinel.local_addr().unwrap());
    let mut settings = EngineDnsSettings {
        nameservers: vec![trap.clone()],
        fallback: vec![trap],
        fallback_domain: vec!["+.private.test".into()],
        ..Default::default()
    };
    settings.policy.insert(
        "+.private.test".into(),
        vec!["tls://127.0.0.1:1#blocked.invalid".into()],
    );
    let engine = engine_resolver::EngineResolver::from_settings(settings).unwrap();
    let client = engine.client_resolver().unwrap();
    for domain in ["private.test", "host.private.test"] {
        assert!(engine.uses_policy(domain));
        for v6 in [false, true] {
            assert!(engine.resolve_ips(domain, v6).is_err());
        }
        for kind in [RrType::A, RrType::AAAA, RrType::TXT] {
            assert!(
                client
                    .resolve(&Name::from_ascii(domain).unwrap(), kind)
                    .is_err()
            );
        }
    }
    client.shutdown();
    assert_eq!(
        sentinel.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
}

#[test]
fn encrypted_lookup_failure_does_not_use_the_system_answer() {
    for role in ["primary", "bootstrap", "fallback"] {
        assert_encrypted_failure(role);
    }
}

/// Whether this process has anything to verify an encrypted upstream against.
///
/// The engine fails closed at two different points: it refuses an encrypted
/// upstream outright when the process holds no trust roots, and it rejects a
/// peer whose certificate does not verify when it does. Both are the same
/// policy, but only the second puts a TLS record on the wire — and a headless
/// container, or a sandbox that cannot read the platform certificate store,
/// offers no roots at all. Asking the engine for its store keeps this test
/// meaningful in both, instead of demanding a handshake the host cannot
/// produce.
fn has_trust_roots() -> bool {
    !corduit::common::roots::system_root_store().is_empty()
}

fn assert_encrypted_failure(role: &str) {
    let listener = TcpListener::bind("127.0.0.1:0").unwrap();
    let port = listener.local_addr().unwrap().port();
    listener.set_nonblocking(true).unwrap();
    let peer = has_trust_roots().then(|| {
        std::thread::spawn(move || {
            let deadline = MonotonicInstant::after(Duration::from_seconds(10));
            loop {
                match listener.accept() {
                    Ok((mut stream, _)) => {
                        // Windows can inherit nonblocking mode from the listener.
                        stream.set_nonblocking(false).unwrap();
                        stream
                            .set_read_timeout(Some(Duration::from_seconds(3).to_std().unwrap()))
                            .unwrap();
                        let mut header = [0; 3];
                        stream.read_exact(&mut header).unwrap();
                        return header;
                    }
                    Err(e) if e.kind() == std::io::ErrorKind::WouldBlock => {
                        assert!(
                            MonotonicInstant::now() < deadline,
                            "no encrypted connection arrived"
                        );
                        std::thread::sleep(Duration::from_millis(10).to_std().unwrap());
                    }
                    Err(e) => panic!("accept: {e}"),
                }
            }
        })
    });
    let endpoint = format!("tls://127.0.0.1:{port}#resolver.test");
    let mut settings = EngineDnsSettings::default();
    match role {
        "primary" => settings.nameservers = vec![endpoint],
        "bootstrap" => {
            settings.nameservers = vec!["tls://resolver.test".into()];
            settings.default_nameserver = vec![endpoint];
        }
        "fallback" => {
            settings.nameservers = vec!["tls://127.0.0.1:1#unused.test".into()];
            settings.fallback = vec![endpoint];
            settings.fallback_domain = vec![PROBE_HOST.into()];
        }
        _ => unreachable!(),
    }
    engine_resolver::configure(settings);
    let result = corduit::common::socket::resolve_host(
        PROBE_HOST,
        80,
        Duration::from_seconds(8).to_std().unwrap(),
    );
    engine_resolver::clear();
    assert!(
        result.is_err(),
        "failed encrypted {role} lookup bypassed DNS policy: {result:?}"
    );
    let Some(peer) = peer else {
        return;
    };
    let header = peer
        .join()
        .unwrap_or_else(|_| panic!("no TLS handshake for {role}; resolver returned {result:?}"));
    assert_eq!(header[0], 0x16, "expected a TLS handshake record");
    assert_eq!(header[1], 0x03, "expected a TLS record version");
}
