use corduit::api;
use recurse_x::{Message, RData, Record, RrClass, RrType};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{Ipv4Addr, Ipv6Addr, SocketAddr, TcpListener, TcpStream, UdpSocket};
use std::sync::mpsc;
use std::time::Duration;

const TIMEOUT: Duration = Duration::from_secs(8);

fn proxy_peer(listener: TcpListener, target: String, response: &'static [u8]) {
    let deadline = std::time::Instant::now() + TIMEOUT;
    listener.set_nonblocking(true).unwrap();
    let mut socket = loop {
        match listener.accept() {
            Ok((socket, _)) => break socket,
            Err(error) if error.kind() == std::io::ErrorKind::WouldBlock => {
                assert!(std::time::Instant::now() < deadline, "no proxy connection");
                std::thread::sleep(Duration::from_millis(10));
            }
            Err(error) => panic!("proxy accept failed: {error}"),
        }
    };
    socket.set_nonblocking(false).unwrap();
    socket.set_read_timeout(Some(TIMEOUT)).unwrap();
    let mut reader = BufReader::new(&mut socket);
    let request = read_headers(&mut reader);
    assert_eq!(
        request.split_ascii_whitespace().take(2).collect::<Vec<_>>(),
        ["CONNECT", &target]
    );
    socket.write_all(b"HTTP/1.1 200 OK\r\n\r\n").unwrap();
    let mut payload = [0; 5];
    socket.read_exact(&mut payload).unwrap();
    assert_eq!(&payload, b"probe");
    socket.write_all(response).unwrap();
}

fn read_headers(reader: &mut impl BufRead) -> String {
    let mut headers = String::new();
    while !headers.ends_with("\r\n\r\n") {
        assert_ne!(reader.read_line(&mut headers).unwrap(), 0, "{headers}");
    }
    headers
}

fn connect(port: u16, target: &str) -> (String, BufReader<TcpStream>) {
    let endpoint = SocketAddr::from((Ipv4Addr::LOCALHOST, port));
    let mut stream = TcpStream::connect_timeout(&endpoint, TIMEOUT).unwrap();
    stream.set_read_timeout(Some(TIMEOUT)).unwrap();
    write!(
        stream,
        "CONNECT {target} HTTP/1.1\r\nHost: {target}\r\n\r\n"
    )
    .unwrap();
    let mut stream = BufReader::new(stream);
    (read_headers(&mut stream), stream)
}

#[test]
fn named_ipv4_and_ipv6_proxies_relay_traffic_without_direct_fallback() {
    let dns = UdpSocket::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    dns.set_read_timeout(Some(Duration::from_millis(100)))
        .unwrap();
    let dns_address = dns.local_addr().unwrap();
    let (records, observed) = mpsc::channel();
    let (finish, stopped) = mpsc::channel();
    let dns_worker = std::thread::spawn(move || {
        let mut bytes = [0; 1232];
        while stopped.try_recv() == Err(mpsc::TryRecvError::Empty) {
            let (length, client) = match dns.recv_from(&mut bytes) {
                Ok(packet) => packet,
                Err(error)
                    if matches!(
                        error.kind(),
                        std::io::ErrorKind::WouldBlock | std::io::ErrorKind::TimedOut
                    ) =>
                {
                    continue;
                }
                Err(error) => panic!("DNS fixture failed: {error}"),
            };
            let mut reply = Message::parse(&bytes[..length]).unwrap();
            reply.flags.qr = true;
            reply.flags.ra = true;
            let question = reply.question().unwrap();
            let host = question.qname.to_string().to_ascii_lowercase();
            let host = host.trim_end_matches('.');
            let data = match (host, question.qtype) {
                ("v4.proxy.test", RrType::A) => Some(RData::A(Ipv4Addr::LOCALHOST)),
                ("v6.proxy.test", RrType::AAAA) => Some(RData::Aaaa(Ipv6Addr::LOCALHOST)),
                _ => None,
            };
            if let Some(rdata) = data {
                records.send(host.to_owned()).unwrap();
                reply.answers.push(Record {
                    name: question.qname.clone(),
                    rr_type: question.qtype,
                    class: RrClass::IN,
                    ttl: 60,
                    rdata,
                });
            }
            dns.send_to(&reply.to_bytes().unwrap(), client).unwrap();
        }
    });

    let v4_proxy = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let v6_proxy = TcpListener::bind((Ipv6Addr::LOCALHOST, 0)).unwrap();
    let v4_port = v4_proxy.local_addr().unwrap().port();
    let v6_port = v6_proxy.local_addr().unwrap().port();
    let direct_trap = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let v4_target = direct_trap.local_addr().unwrap().to_string();
    let v6_target = "destination.test:443";
    let inbound = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
    let port = inbound.local_addr().unwrap().port();
    let config = format!(
        r#"{{
          "general":{{"mode":"rule","ipv6":true,"mixed_port":{port},"bind_address":"127.0.0.1","allow_lan":false,"log_level":"warn","tcp_concurrent":false}},
          "dns":{{"enable":true,"listen":"127.0.0.1:0","nameservers":["{dns_address}"],"fallback":[],"enhanced_mode":"normal"}},
          "inbounds":[{{"inbound_type":"mixed","tag":"mixed","listen":"127.0.0.1","port":{port},"options":"{{}}"}}],
          "outbounds":[
            {{"outbound_type":"direct","tag":"DIRECT","options":"{{}}"}},
            {{"outbound_type":"http","tag":"via-v4","server":"v4.proxy.test","port":{v4_port},"options":"{{}}"}},
            {{"outbound_type":"http","tag":"via-v6","server":"v6.proxy.test","port":{v6_port},"options":"{{}}"}}
          ],
          "rules":[
            {{"rule_type":"domain","payload":"destination.test","outbound":"via-v6"}},
            {{"rule_type":"ip_cidr","payload":"127.0.0.1/32","outbound":"via-v4"}},
            {{"rule_type":"match","payload":"","outbound":"DIRECT"}}
          ]
        }}"#
    );
    drop(inbound);
    api::initialize_corduit(config).unwrap();
    api::start_corduit().unwrap();
    for (proxy, target, record, expected) in [
        (v4_proxy, v4_target.as_str(), "v4.proxy.test", b"via-v4"),
        (v6_proxy, v6_target, "v6.proxy.test", b"via-v6"),
    ] {
        let authority = target.to_owned();
        let peer = std::thread::spawn(move || proxy_peer(proxy, authority, expected));
        let (headers, mut client) = connect(port, target);
        assert_eq!(headers.split_ascii_whitespace().nth(1), Some("200"));
        client.get_mut().write_all(b"probe").unwrap();
        let mut response = [0; 6];
        client.read_exact(&mut response).unwrap();
        assert_eq!(&response, expected);
        assert_eq!(observed.recv_timeout(TIMEOUT).unwrap(), record);
        peer.join().unwrap();
    }

    let (_, mut client) = connect(port, &v4_target);
    // The inbound acknowledges CONNECT before dialing. The flow must close
    // when the proxy is gone, without reaching the listening destination.
    match client.read(&mut [0]) {
        Ok(0) => (),
        Err(error) if error.kind() == std::io::ErrorKind::ConnectionReset => (),
        outcome => panic!("failed proxy left the client connected: {outcome:?}"),
    }
    direct_trap.set_nonblocking(true).unwrap();
    assert_eq!(
        direct_trap.accept().unwrap_err().kind(),
        std::io::ErrorKind::WouldBlock
    );
    api::stop_corduit().unwrap();
    finish.send(()).unwrap();
    dns_worker.join().unwrap();
}
