//! Keep real SOCKS5 relays open while comparing the dashboard APIs with the
//! connection list. Set ARCADIA_TEST_CONNECTIONS=2016 for a high-load run.
use rust_lib_arcadiaplus::api;
use rust_lib_arcadiaplus::clock::MonotonicInstant;
use std::io::{Read, Write};
use std::net::{Ipv4Addr, TcpListener, TcpStream};
use tzcraft::Duration;

const TIMEOUT: Duration = Duration::from_seconds(10);

#[test]
fn dashboard_matches_open_and_drained_relays() {
    let count = std::env::var("ARCADIA_TEST_CONNECTIONS")
        .map(|value| value.parse::<usize>().unwrap())
        .unwrap_or(32);
    assert!((2..=2048).contains(&count));
    let runtime = tokio::runtime::Builder::new_current_thread()
        .build()
        .unwrap();
    let remote = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let target = remote.local_addr().unwrap().port();
    let inbound = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let address = inbound.local_addr().unwrap();
    let port = address.port();
    let config = format!(
        r#"{{
        "general":{{"mode":"rule","mixed_port":{port},"bind_address":"127.0.0.1","allow_lan":false,"log_level":"warn","ipv6":false,"tcp_concurrent":false}},
        "dns":{{"enable":false,"listen":"127.0.0.1:0","nameservers":[],"fallback":[],"enhanced_mode":"normal"}},
        "inbounds":[{{"inbound_type":"mixed","tag":"mixed","listen":"127.0.0.1","port":{port},"options":"{{}}"}}],
        "outbounds":[{{"outbound_type":"direct","tag":"DIRECT","options":"{{}}"}}],
        "rules":[{{"rule_type":"match","payload":"","outbound":"DIRECT"}}]
    }}"#
    );
    drop(inbound);
    runtime.block_on(api::initialize_corduit(config)).unwrap();
    runtime.block_on(api::start_corduit()).unwrap();
    remote.set_nonblocking(true).unwrap();
    let mut relays = Vec::with_capacity(count);
    for _ in 0..count {
        let mut client = TcpStream::connect_timeout(&address, TIMEOUT.to_std().unwrap()).unwrap();
        client
            .set_read_timeout(Some(TIMEOUT.to_std().unwrap()))
            .unwrap();
        let [hi, lo] = target.to_be_bytes();
        client
            .write_all(&[5, 1, 0, 5, 1, 0, 1, 127, 0, 0, 1, hi, lo, 42])
            .unwrap();
        let mut reply = [0; 12];
        client.read_exact(&mut reply).unwrap();
        assert_eq!(&reply[..6], &[5, 0, 5, 0, 0, 1]);
        let deadline = MonotonicInstant::after(TIMEOUT);
        let mut peer = loop {
            match remote.accept() {
                Ok((connection, _)) => break connection,
                Err(e)
                    if e.kind() == std::io::ErrorKind::WouldBlock
                        && MonotonicInstant::now() < deadline =>
                {
                    std::thread::sleep(Duration::from_millis(1).to_std().unwrap());
                }
                Err(e) => panic!("accept after {} relays: {e}", relays.len()),
            }
        };
        peer.set_nonblocking(false).unwrap();
        peer.set_read_timeout(Some(TIMEOUT.to_std().unwrap()))
            .unwrap();
        let mut payload = [0];
        peer.read_exact(&mut payload).unwrap();
        assert_eq!(payload, [42]);
        relays.push((client, peer));
    }
    for expected in [count, 1, 0] {
        relays.truncate(expected);
        let deadline = MonotonicInstant::after(TIMEOUT);
        loop {
            let stats = runtime.block_on(api::get_connection_stats()).unwrap();
            assert_eq!(stats.0, count as u64);
            if stats.3 == expected as u64 {
                break;
            }
            assert!(
                MonotonicInstant::now() < deadline,
                "still tracking {} of {count}",
                stats.3
            );
            std::thread::sleep(Duration::from_millis(10).to_std().unwrap());
        }
        let status = runtime.block_on(api::get_corduit_status()).unwrap();
        let traffic = runtime.block_on(api::get_traffic_stats_dto()).unwrap();
        let rows = runtime.block_on(api::get_connections()).unwrap();
        assert_eq!(status.connection_count as usize, expected);
        assert_eq!(traffic.connection_count as usize, expected);
        assert_eq!(rows.len(), expected);
        eprintln!("active = {expected}, cumulative = {count}");
    }
    runtime.block_on(api::stop_corduit()).unwrap();
}
