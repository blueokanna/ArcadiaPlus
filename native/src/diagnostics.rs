use std::net::{IpAddr, SocketAddr};
use std::sync::{
    Arc,
    atomic::{AtomicBool, Ordering},
};
use std::thread::{self, JoinHandle};
use std::time::Instant;

use nextjson::{NsonDeserialize, NsonSerialize};
use rust_lib_arcadiaplus as core;

pub struct Service {
    pub name: &'static str,
    pub symbol: &'static [u8],
    pub tint: Option<[u32; 2]>,
    url: &'static str,
}

macro_rules! service {
    ($key:literal, $name:literal, $url:literal, $tint:expr) => {
        Service {
            name: $name,
            url: $url,
            tint: $tint,
            symbol: include_bytes!(concat!(env!("OUT_DIR"), "/", $key, ".rgba")),
        }
    };
}

pub const SERVICES: [Service; 8] = [
    service!(
        "disney",
        "Disney+",
        "https://www.disneyplus.com/robots.txt",
        Some([0x00796b, 0x5bdfc6])
    ),
    service!(
        "google",
        "Google",
        "https://www.google.com/generate_204",
        None
    ),
    service!(
        "github",
        "GitHub",
        "https://github.com/robots.txt",
        Some([0x191d23, 0xdce1eb])
    ),
    service!(
        "gemini",
        "Gemini",
        "https://gemini.google.com/robots.txt",
        Some([0x804208, 0xffb68b])
    ),
    service!(
        "claude",
        "Claude",
        "https://claude.ai/robots.txt",
        Some([0xa74318, 0xffb68b])
    ),
    service!("muse", "Muse AI", "https://muse.ai/robots.txt", None),
    service!(
        "youtube",
        "YouTube",
        "https://www.youtube.com/generate_204",
        Some([0xb71025, 0xff8790])
    ),
    service!(
        "chatgpt",
        "ChatGPT",
        "https://chatgpt.com/robots.txt",
        Some([0x22242b, 0xe4e7ef])
    ),
];

#[derive(Clone, Copy, Debug, PartialEq, Eq, NsonSerialize, NsonDeserialize)]
#[nextjson(rename_all = "snake_case")]
pub enum Request {
    Services,
    Exit,
    SpeedDirect,
    SpeedProxy,
}

#[derive(Clone, Copy)]
pub struct Observation {
    pub status: u16,
    pub latency_ms: u128,
}

#[derive(NsonDeserialize)]
pub struct Exit {
    pub ip: IpAddr,
    pub city: Option<String>,
    pub country: Option<String>,
    #[nextjson(alias = "aso")]
    pub organization: Option<String>,
    pub asn: Option<u32>,
    latitude: Option<f32>,
    longitude: Option<f32>,
}

impl Exit {
    pub fn coordinates(&self) -> Option<crate::renderer::globe::Coordinates> {
        crate::renderer::globe::Coordinates::new(self.latitude?, self.longitude?)
    }
}

pub struct ExitLookup {
    pub via_proxy: bool,
    pub addresses: [Option<Exit>; 2],
}

impl ExitLookup {
    pub fn location(&self) -> Option<&Exit> {
        let mut addresses = self.addresses.iter().flatten();
        addresses
            .clone()
            .find(|exit| exit.coordinates().is_some())
            .or_else(|| addresses.next())
    }
}

pub enum Reading {
    Services {
        proxy: bool,
        readings: [Option<Observation>; 8],
    },
    Exit(ExitLookup),
    Speed(core::SpeedMeasurement),
}

const EXIT_ENDPOINTS: [[&str; 2]; 2] = [
    ["https://api-ipv4.ip.sb/geoip", "https://v4.ident.me/json"],
    ["https://api-ipv6.ip.sb/geoip", "https://v6.ident.me/json"],
];

async fn exit_address(
    index: usize,
    listener: Option<SocketAddr>,
    cancelled: &AtomicBool,
) -> Option<Exit> {
    let mut address = None;
    for url in EXIT_ENDPOINTS[index] {
        if cancelled.load(Ordering::Acquire) {
            break;
        }
        let Ok((200, bytes)) = core::native::diagnostic_http(url, listener, true).await else {
            continue;
        };
        let Ok(exit) = nextjson::from_slice::<Exit>(&bytes) else {
            continue;
        };
        if exit.ip.is_ipv4() != (index == 0) {
            continue;
        }
        if exit.coordinates().is_some() {
            return Some(exit);
        }
        address.get_or_insert(exit);
    }
    address
}

pub struct Job {
    thread: JoinHandle<()>,
    cancelled: Arc<AtomicBool>,
    probe: Arc<core::SpeedProbe>,
}

impl Job {
    pub fn open(
        request: Request,
        listener: Option<SocketAddr>,
        running: bool,
        reply: impl FnOnce(Result<Reading, String>) + Send + 'static,
    ) -> std::io::Result<Self> {
        let cancelled = Arc::new(AtomicBool::new(false));
        let probe = Arc::new(core::SpeedProbe::new());
        let job_cancelled = cancelled.clone();
        let job_probe = probe.clone();
        let thread = thread::Builder::new()
            .name("arcadia-diagnostics".into())
            .spawn(move || {
                let result = tokio::runtime::Builder::new_current_thread()
                    .enable_all()
                    .build()
                    .map_err(|_| "Could not start network diagnostics".to_owned())
                    .and_then(|runtime| {
                        runtime.block_on(measure(
                            request,
                            listener,
                            running,
                            &job_probe,
                            &job_cancelled,
                        ))
                    });
                reply(result);
            })?;
        Ok(Self {
            thread,
            cancelled,
            probe,
        })
    }

    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::Release);
        self.probe.cancel();
    }

    pub fn join(self) {
        let _ = self.thread.join();
    }
}

async fn measure(
    request: Request,
    listener: Option<SocketAddr>,
    running: bool,
    speed: &core::SpeedProbe,
    cancelled: &AtomicBool,
) -> Result<Reading, String> {
    if matches!(request, Request::Services | Request::Exit) && running && listener.is_none() {
        return Err(
            "These diagnostics require an HTTP or mixed listener while the proxy is active".into(),
        );
    }
    let result = match request {
        Request::Services => {
            let mut readings = [None; SERVICES.len()];
            let mut probes = tokio::task::JoinSet::new();
            let mut targets = SERVICES.iter().enumerate();
            loop {
                while probes.len() < 3 && !cancelled.load(Ordering::Acquire) {
                    let Some((index, service)) = targets.next() else {
                        break;
                    };
                    probes.spawn(async move {
                        let start = Instant::now();
                        let result = core::native::diagnostic_http(service.url, listener, false)
                            .await
                            .ok()
                            .map(|(status, _)| Observation {
                                status,
                                latency_ms: start.elapsed().as_millis(),
                            });
                        (index, result)
                    });
                }
                let Some(probe) = probes.join_next().await else {
                    break;
                };
                if let Ok((index, result)) = probe {
                    readings[index] = result;
                }
            }
            Reading::Services {
                proxy: listener.is_some(),
                readings,
            }
        }
        Request::Exit => {
            let (v4, v6) = tokio::join!(
                exit_address(0, listener, cancelled),
                exit_address(1, listener, cancelled)
            );
            if v4.is_none() && v6.is_none() && !cancelled.load(Ordering::Acquire) {
                return Err("Could not determine the exit IP location".into());
            }
            Reading::Exit(ExitLookup {
                via_proxy: listener.is_some(),
                addresses: [v4, v6],
            })
        }
        Request::SpeedDirect | Request::SpeedProxy => {
            let tag = if request == Request::SpeedProxy {
                if !running {
                    return Err("Start the proxy before testing a proxy path".into());
                }
                let mut tags = core::speed_proxy_tags().await?;
                tags.sort_unstable();
                Some(
                    tags.into_iter()
                        .next()
                        .ok_or("The active profile has no TCP proxy path")?,
                )
            } else {
                None
            };
            Reading::Speed(
                speed
                    .measure(tag)
                    .await
                    .map_err(|_| "The speed test did not complete".to_owned())?,
            )
        }
    };
    if cancelled.load(Ordering::Acquire) {
        Err(String::new())
    } else {
        Ok(result)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn exit_details_use_the_same_address_as_the_globe() {
        let v4 = nextjson::from_str(r#"{"ip":"203.0.113.1","city":"Test IPv4"}"#).unwrap();
        let v6 = nextjson::from_str(
            r#"{"ip":"2001:db8::1","city":"Test IPv6","latitude":0.0,"longitude":0.0,"aso":"Test Network"}"#,
        )
        .unwrap();
        let lookup = ExitLookup {
            via_proxy: false,
            addresses: [Some(v4), Some(v6)],
        };
        let location = lookup.location().unwrap();
        assert!(location.ip.is_ipv6());
        assert_eq!(location.city.as_deref(), Some("Test IPv6"));
        assert_eq!(location.organization.as_deref(), Some("Test Network"));
        assert!(location.coordinates().is_some());
    }
}
