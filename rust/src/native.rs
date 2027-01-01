//! In-process entry points for the native application.

use std::net::{IpAddr, Ipv4Addr, SocketAddr};

use corduit::engine::config::{Config, InboundConfig, InboundType};

pub const MAX_PROFILE_BYTES: usize = 16 * 1024 * 1024;
pub const DIAGNOSTIC_PAGE_SIZE: u32 = crate::diagnostics::WINDOW as u32;

pub struct Traffic {
    pub stats: crate::TrafficStats,
    pub connection_count: usize,
}

pub async fn traffic() -> Result<Traffic, String> {
    crate::api::run(|| {
        let stats = corduit::api::get_traffic_stats()?.into();
        let connection_count = corduit::engine::global_tracker().active_count();
        Ok::<_, corduit::CorduitError>(Traffic {
            stats,
            connection_count,
        })
    })
    .await
}

/// Lease the current user's WinINet proxy settings for a running local listener.
/// Corduit restores the saved settings only while it still owns the selection.
#[cfg(windows)]
pub async fn set_system_proxy(port: Option<u16>) -> Result<(), String> {
    crate::api::run(move || match port {
        Some(port) => corduit::api::enable_system_proxy(port),
        None => corduit::api::disable_system_proxy(),
    })
    .await
}

#[cfg(windows)]
pub async fn system_proxy_active() -> Result<bool, String> {
    crate::api::run(corduit::api::is_system_proxy_enabled).await
}

#[derive(Debug, Clone)]
pub struct Listener {
    pub protocol: &'static str,
    pub address: SocketAddr,
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::clock::MonotonicInstant;
    use std::io::{BufRead, BufReader, Read, Write};
    use std::net::{TcpListener, TcpStream};
    use tzcraft::Duration;

    #[test]
    fn native_policy_rebinds_lan_ports_and_disables_automatic_capture() {
        let profile = LocalProfile::parse(
            r#"
mixed-port: 37890
allow-lan: true
bind-address: '*'
external-controller: 127.0.0.1:9090
secret: test-only
tun:
  enable: true
proxies: []
rules:
  - MATCH,DIRECT
"#,
        )
        .expect("portable Clash profile");
        assert_eq!(profile.listeners().len(), 1);
        assert_eq!(
            profile.listeners()[0].address,
            "127.0.0.1:37890".parse().unwrap()
        );
        let config = Config::import_portable_text(&profile.json).unwrap().config;
        assert!(!config.general.allow_lan);
        assert!(!config.general.tun.enable);
        assert!(config.general.external_controller.is_none());
        assert!(config.general.secret.is_none());
    }

    #[test]
    fn native_profile_starts_a_working_http_relay_and_releases_its_port() {
        let _network = crate::engine_profile::NETWORK_TEST_LOCK.lock();
        let origin = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let destination = origin.local_addr().unwrap();
        let reservation = TcpListener::bind((Ipv4Addr::LOCALHOST, 0)).unwrap();
        let listen = reservation.local_addr().unwrap();
        let profile = LocalProfile::parse(&format!(
            "mixed-port: {}\nproxies: []\nrules:\n  - IP-CIDR,127.0.0.1/32,DIRECT,no-resolve\n  - MATCH,REJECT\n",
            listen.port(),
        ))
        .unwrap();
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .unwrap();
        drop(reservation);
        runtime.block_on(profile.start()).unwrap();
        origin.set_nonblocking(true).unwrap();
        let server = std::thread::spawn(move || -> std::io::Result<()> {
            let deadline = MonotonicInstant::after(Duration::from_seconds(3));
            let stream = loop {
                match origin.accept() {
                    Ok((stream, _)) => break stream,
                    Err(error)
                        if error.kind() == std::io::ErrorKind::WouldBlock
                            && MonotonicInstant::now() < deadline =>
                    {
                        std::thread::sleep(Duration::from_millis(10).to_std().unwrap());
                    }
                    Err(error) => return Err(error),
                }
            };
            stream.set_nonblocking(false)?;
            stream.set_read_timeout(Some(Duration::from_seconds(2).to_std().unwrap()))?;
            let mut reader = BufReader::new(stream);
            let mut request = String::new();
            while !request.ends_with("\r\n\r\n") {
                if reader.read_line(&mut request)? == 0 {
                    return Err(std::io::ErrorKind::UnexpectedEof.into());
                }
            }
            reader.get_mut().write_all(
                b"HTTP/1.1 200 OK\r\nContent-Length: 7\r\nConnection: close\r\n\r\narcadia",
            )
        });
        let result = (|| -> std::io::Result<String> {
            let mut client =
                TcpStream::connect_timeout(&listen, Duration::from_seconds(2).to_std().unwrap())?;
            client.set_read_timeout(Some(Duration::from_seconds(3).to_std().unwrap()))?;
            write!(
                client,
                "GET http://{destination}/ HTTP/1.1\r\nHost: {destination}\r\nConnection: close\r\n\r\n"
            )?;
            let mut response = String::new();
            client.read_to_string(&mut response)?;
            Ok(response)
        })();
        runtime.block_on(crate::stop_proxy()).unwrap();
        let origin_result = server.join().unwrap();
        let response = result.unwrap();
        assert!(
            origin_result.is_ok(),
            "Origin: {origin_result:?}\n{response}"
        );
        assert!(response.starts_with("HTTP/1.1 200 "), "{response}");
        assert!(response.ends_with("arcadia"), "{response}");
        assert!(
            TcpStream::connect_timeout(&listen, Duration::from_seconds(1).to_std().unwrap())
                .is_err()
        );
    }
}

/// A validated portable profile with the application's local listener policy applied.
pub struct LocalProfile {
    json: String,
    listeners: Vec<Listener>,
}

impl LocalProfile {
    pub fn parse(text: &str) -> Result<Self, String> {
        if text.len() > MAX_PROFILE_BYTES || text.trim().is_empty() {
            return Err("The profile must contain between 1 byte and 16 MiB of text".into());
        }
        let mut profile = Config::import_portable_text(text.trim_start_matches('\u{feff}'))
            .map_err(|_| "Corduit could not validate this portable profile".to_owned())?;
        let config = &mut profile.config;
        let general = &mut config.general;
        let loopback = Ipv4Addr::LOCALHOST.to_string();
        general.allow_lan = false;
        general.bind_address.clone_from(&loopback);
        general.tun.enable = false;
        general.external_controller = None;
        general.external_ui = None;
        general.secret = None;

        if config.inbounds.is_empty() {
            let port = general.mixed_port.unwrap_or(7890);
            general.mixed_port = Some(port);
            config.inbounds.push(InboundConfig {
                inbound_type: InboundType::Mixed,
                tag: "arcadia-local".into(),
                listen: loopback.clone(),
                port,
                options: Default::default(),
            });
        }
        let mut listeners = Vec::with_capacity(config.inbounds.len());
        for inbound in &mut config.inbounds {
            let protocol = match inbound.inbound_type {
                InboundType::Http => "HTTP",
                InboundType::Socks5 => "SOCKS5",
                InboundType::Mixed => "HTTP / SOCKS5",
                _ => return Err("Only HTTP, SOCKS5 and mixed listeners are supported".into()),
            };
            let mut ip = inbound
                .listen
                .parse::<IpAddr>()
                .map_err(|_| "Invalid listener address")?;
            if !ip.is_loopback() {
                ip = Ipv4Addr::LOCALHOST.into();
                inbound.listen.clone_from(&loopback);
            }
            if inbound.port == 0 {
                return Err("Local listeners require an explicit port".into());
            }
            listeners.push(Listener {
                protocol,
                address: SocketAddr::new(ip, inbound.port),
            });
        }

        if config.dns.enable && !config.dns.listen.is_empty() {
            let address = config
                .dns
                .listen
                .parse::<SocketAddr>()
                .map_err(|_| "The DNS listener requires an IP address and port")?;
            if !address.ip().is_loopback() {
                config.dns.listen =
                    SocketAddr::new(Ipv4Addr::LOCALHOST.into(), address.port()).to_string();
            }
        }
        config.dns.persist = None;

        profile
            .validate()
            .map_err(|_| "The profile is incompatible with local listener settings".to_owned())?;
        let json = nextjson::to_string(&profile).map_err(|_| "Could not encode the profile")?;
        if json.len() > MAX_PROFILE_BYTES {
            return Err("The normalized profile exceeds 16 MiB".into());
        }
        Ok(Self { json, listeners })
    }

    pub fn listeners(&self) -> &[Listener] {
        &self.listeners
    }

    pub async fn start(&self) -> Result<(), String> {
        crate::start_proxy_from_yaml(self.json.clone()).await
    }
}
