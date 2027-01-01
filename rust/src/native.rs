//! In-process entry points for the native application.

use std::borrow::Cow;
use std::net::{IpAddr, Ipv4Addr, SocketAddr};

use corduit::engine::config::{Config, InboundConfig, InboundType};
pub use corduit::engine::config::{DnsMode, LogLevel};
use nextjson::{NsonDeserialize, NsonSerialize};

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

/// Fetch an HTTPS diagnostic endpoint directly or through the selected loopback HTTP listener.
pub async fn diagnostic_http(
    url: &'static str,
    proxy: Option<SocketAddr>,
    keep_body: bool,
) -> Result<(u16, Vec<u8>), String> {
    crate::api::run(move || {
        use courierust::courierust_client::{Client, ClientConfig, TlsSettings};

        const LIMIT: usize = 64 * 1024;
        let timeout = std::time::Duration::from_secs(5);
        let response = Client::with_config(ClientConfig {
            connect_timeout: Some(timeout),
            handshake_timeout: Some(timeout),
            read_timeout: Some(timeout),
            max_redirects: 0,
            max_connections_per_host: 0,
            max_body: LIMIT,
            max_header_list: LIMIT,
            proxy: proxy.map(|listener| format!("http://{listener}")),
            tls: Some(TlsSettings {
                roots: corduit::common::roots::system_root_store().clone(),
                ..TlsSettings::default()
            }),
            ..ClientConfig::default()
        })
        .get(url)?;
        let status = response.status.as_u16();
        let body = if keep_body && status == 200 {
            response.body.collect_limited(LIMIT)?.into_vec()
        } else {
            Vec::new()
        };
        Ok::<_, courierust::Error>((status, body))
    })
    .await
}

pub async fn download_profile(url: String) -> Result<String, String> {
    use std::time::{Duration, Instant};

    use courierust::courierust_client::{Client, ClientConfig, TlsSettings};
    use fluent_uri::{Iri, IriRef};

    crate::api::run(move || {
        let invalid_url = "Enter a valid HTTP or HTTPS subscription URL";
        let download_failed = "Could not download the subscription";
        let mut url = Iri::parse(url).map_err(|_| invalid_url)?;
        let deadline = Instant::now() + Duration::from_secs(12);
        let mut https = false;
        for _ in 0..=8 {
            url.set_fragment(None);
            let scheme = url.scheme().as_str();
            let secure = scheme.eq_ignore_ascii_case("https");
            if !secure && (https || !scheme.eq_ignore_ascii_case("http")) {
                return Err(invalid_url);
            }
            if !url.authority().is_some_and(|authority| {
                authority.userinfo().is_none() && !authority.host().is_empty()
            }) {
                return Err(invalid_url);
            }
            https = secure;

            let timeout = deadline.saturating_duration_since(Instant::now());
            if timeout.is_zero() {
                return Err(download_failed);
            }
            let response = Client::with_config(ClientConfig {
                connect_timeout: Some(timeout),
                read_timeout: Some(timeout),
                handshake_timeout: Some(timeout),
                max_body: MAX_PROFILE_BYTES,
                max_header_list: 64 * 1024,
                max_redirects: 0,
                tls: secure.then(|| TlsSettings {
                    roots: corduit::common::roots::system_root_store().clone(),
                    ..TlsSettings::default()
                }),
                ..ClientConfig::default()
            })
            .get(url.as_str())
            .map_err(|_| download_failed)?;
            if Instant::now() >= deadline {
                return Err(download_failed);
            }
            match response.status.as_u16() {
                200..=299 => {
                    let bytes = response
                        .body
                        .collect_limited(MAX_PROFILE_BYTES)
                        .map_err(|_| "Could not read the subscription profile")?;
                    return String::from_utf8(bytes.into_vec())
                        .map_err(|_| "The profile must be UTF-8 text");
                }
                301 | 302 | 303 | 307 | 308 => {
                    let location = response
                        .headers
                        .get("location")
                        .and_then(|value| value.to_str().ok())
                        .map(str::trim)
                        .filter(|value| !value.is_empty())
                        .ok_or(download_failed)?;
                    let target = IriRef::parse(location).map_err(|_| invalid_url)?;
                    url = target.resolve_against(&url).map_err(|_| invalid_url)?;
                }
                _ => return Err("The subscription server did not return a profile"),
            }
        }
        Err("The subscription server returned too many redirects")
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

#[cfg(target_os = "android")]
pub fn start_android_vpn(fd: i32) -> bool {
    if fd < 0 || !corduit::android_jni::is_jni_initialized() {
        return false;
    }
    corduit::api::set_android_vpn_fd(fd);
    corduit::api::start_android_vpn().unwrap_or(false)
}

#[cfg(windows)]
pub async fn is_process_elevated() -> Result<bool, String> {
    crate::api::run(|| Ok::<_, std::convert::Infallible>(corduit::api::is_process_elevated())).await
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
    fn native_profile_accepts_a_trailing_carriage_return() {
        let profile =
            LocalProfile::parse("mixed-port: 38823\r\nproxies: []\r\nrules:\r\n  - MATCH,DIRECT\r")
                .unwrap();
        assert_eq!(profile.listeners()[0].address.port(), 38823);
    }

    #[test]
    fn native_overrides_keep_the_saved_profile_and_local_listener_policy() {
        let saved = LocalProfile::parse(
            "mixed-port: 38823\nproxies: []\nrules:\n  - MATCH,DIRECT\ndns:\n  listen: 0.0.0.0:1053\n  enable: false\n",
        )
        .unwrap();
        let options = LocalOptions {
            ipv6: Some(true),
            log_level: Some(LogLevel::Warning),
            tcp_concurrent: Some(true),
            dns_enabled: Some(true),
            dns_mode: Some(DnsMode::FakeIp),
            sniffer_enabled: Some(false),
        };
        let stored = nextjson::to_string(&options).unwrap();
        let overrides = nextjson::from_str(&stored).unwrap();
        assert_eq!(options, overrides);
        let changed = LocalProfile::parse_with_options(&saved.json, overrides).unwrap();
        let active = Config::import_portable_text(&changed.json).unwrap().config;
        assert!(active.general.ipv6);
        assert_eq!(active.general.log_level, LogLevel::Warning);
        assert!(active.general.tcp_concurrent);
        assert_eq!(active.general.sniffer.unwrap().enable, Some(false));
        assert!(active.dns.enable);
        assert_eq!(active.dns.enhanced_mode, DnsMode::FakeIp);
        assert_eq!(active.dns.listen, "127.0.0.1:1053");
        assert_eq!(changed.listeners()[0].address, saved.listeners()[0].address);
        assert!(
            !Config::import_portable_text(&saved.json)
                .unwrap()
                .config
                .dns
                .enable
        );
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
    #[cfg(target_os = "android")]
    vpn_mtu: u16,
}

/// Overrides applied to a local session without rewriting the imported profile.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
#[nextjson(default)]
pub struct LocalOptions {
    pub ipv6: Option<bool>,
    pub log_level: Option<LogLevel>,
    pub tcp_concurrent: Option<bool>,
    pub dns_enabled: Option<bool>,
    pub dns_mode: Option<DnsMode>,
    pub sniffer_enabled: Option<bool>,
}

impl LocalProfile {
    pub fn parse(text: &str) -> Result<Self, String> {
        Self::parse_with_options(text, LocalOptions::default())
    }

    fn parse_with_options(text: &str, options: LocalOptions) -> Result<Self, String> {
        if text.len() > MAX_PROFILE_BYTES || text.trim().is_empty() {
            return Err("The profile must contain between 1 byte and 16 MiB of text".into());
        }
        let text = text.trim_start_matches('\u{feff}');
        let text = match text.strip_suffix('\r') {
            Some(body) => Cow::Owned(format!("{body}\n")),
            None => Cow::Borrowed(text),
        };
        let mut profile = Config::import_portable_text(&text)
            .map_err(|_| "Corduit could not validate this portable profile".to_owned())?;
        let config = &mut profile.config;
        let general = &mut config.general;
        general.ipv6 = options.ipv6.unwrap_or(general.ipv6);
        general.log_level = options.log_level.unwrap_or(general.log_level);
        general.tcp_concurrent = options.tcp_concurrent.unwrap_or(general.tcp_concurrent);
        if let Some(enabled) = options.sniffer_enabled {
            let sniffer = general.sniffer.get_or_insert_with(Default::default);
            sniffer.strategy = None;
            sniffer.enable = Some(enabled);
        }
        config.dns.enable = options.dns_enabled.unwrap_or(config.dns.enable);
        config.dns.enhanced_mode = options.dns_mode.unwrap_or(config.dns.enhanced_mode);
        let loopback = Ipv4Addr::LOCALHOST.to_string();
        general.allow_lan = false;
        general.bind_address.clone_from(&loopback);
        general.tun.enable = false;
        general.external_controller = None;
        general.external_ui = None;
        general.secret = None;
        #[cfg(target_os = "android")]
        let vpn_mtu = general
            .tun
            .mtu
            .unwrap_or(corduit::netstack::DEFAULT_TUN_MTU);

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
        Ok(Self {
            json,
            listeners,
            #[cfg(target_os = "android")]
            vpn_mtu,
        })
    }

    pub fn listeners(&self) -> &[Listener] {
        &self.listeners
    }

    #[cfg(target_os = "android")]
    pub fn vpn_mtu(&self) -> u16 {
        self.vpn_mtu
    }

    pub async fn start(&self) -> Result<(), String> {
        self.start_with_options(LocalOptions::default()).await
    }

    pub async fn start_with_options(&self, options: LocalOptions) -> Result<(), String> {
        let json = if options == LocalOptions::default() {
            self.json.clone()
        } else {
            Self::parse_with_options(&self.json, options)?.json
        };
        crate::start_proxy_from_yaml(json).await
    }
}
