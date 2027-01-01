//! Small dashboard samples and demand-paged connection details for CommonEvent.
use crate::portable::pages::{PAGE_BYTES, Pages};
use corduit::engine::TrackedConnection;
use nextjson::{NsonDeserialize, NsonSerialize};
use parking_lot::Mutex;
use std::sync::Arc;

mod speed;

static FINGERPRINT: Mutex<String> = Mutex::new(String::new());
static PAGES: Mutex<Pages<Arc<TrackedConnection>>> = Mutex::new(Pages::new(r#"{"rows":["#));

pub(crate) fn installed(hash: [u8; 32]) {
    *FINGERPRINT.lock() = crate::portable::fingerprint(&hash);
}

pub(crate) fn clear() {
    speed::clear();
    FINGERPRINT.lock().clear();
    PAGES.lock().discard();
}

// Keep u64 counters out of the JavaScript number representation.
#[derive(NsonSerialize)]
struct Status {
    fingerprint: String,
    mode: i32,
    upload_speed: String,
    download_speed: String,
    direct_upload: String,
    direct_download: String,
    proxy_upload: String,
    proxy_download: String,
    total_connections: String,
    active_connections: String,
}

fn status() -> Option<String> {
    let traffic = crate::TrafficStats::from(corduit::api::get_traffic_stats().ok()?);
    let (total, _, _, active) = corduit::api::get_connection_stats().ok()?;
    nextjson::to_string(&Status {
        fingerprint: FINGERPRINT.lock().clone(),
        mode: corduit::api::get_proxy_mode().ok()?,
        upload_speed: traffic.upload_speed.to_string(),
        download_speed: traffic.download_speed.to_string(),
        direct_upload: traffic.direct_upload.to_string(),
        direct_download: traffic.direct_download.to_string(),
        proxy_upload: traffic.proxy_upload.to_string(),
        proxy_download: traffic.proxy_download.to_string(),
        total_connections: total.to_string(),
        active_connections: active.to_string(),
    })
    .ok()
}

#[derive(NsonSerialize)]
struct ConnectionRow<'a> {
    id: &'a str,
    inbound_tag: &'a str,
    outbound_tag: &'a str,
    host: &'a str,
    destination_ip: Option<String>,
    destination_port: u16,
    protocol: &'a str,
    network: &'a str,
    upload_bytes: String,
    download_bytes: String,
    start_time: String,
    rule: &'a str,
    rule_payload: &'a str,
    process_name: Option<&'a str>,
}

fn encode_connection(row: &TrackedConnection) -> Option<String> {
    nextjson::to_string(&ConnectionRow {
        id: &row.id,
        inbound_tag: &row.inbound_tag,
        outbound_tag: &row.outbound_tag,
        host: &row.host,
        destination_ip: row.destination_ip(),
        destination_port: row.destination_port,
        protocol: &row.protocol,
        network: &row.network,
        upload_bytes: row.get_upload().to_string(),
        download_bytes: row.get_download().to_string(),
        start_time: row.start_timestamp.to_string(),
        rule: &row.rule,
        rule_payload: &row.rule_payload,
        process_name: row.process_name.as_deref(),
    })
    .ok()
}

#[derive(NsonDeserialize)]
struct RuleRequest {
    offset: u32,
    limit: u32,
    refresh: bool,
    needle: Option<String>,
}

#[derive(NsonSerialize)]
struct RuleRow<'a> {
    rule_type: &'a str,
    payload: &'a str,
    outbound: &'a str,
    matched_count: String,
}

fn rule_page(total: u32, offset: u32, hits: u64, rules: &[crate::RuleDto]) -> Option<String> {
    let mut output =
        format!("{{\"total\":{total},\"offset\":{offset},\"total_matches\":\"{hits}\",\"rows\":[");
    for (index, rule) in rules.iter().enumerate() {
        let encoded = nextjson::to_string(&RuleRow {
            rule_type: &rule.rule_type,
            payload: &rule.payload,
            outbound: &rule.outbound,
            matched_count: rule.matched_count.to_string(),
        })
        .ok()?;
        if output.len() + encoded.len() + 3 > PAGE_BYTES {
            if index == 0 {
                return None;
            }
            break;
        }
        if index > 0 {
            output.push(',');
        }
        output.push_str(&encoded);
    }
    output.push_str("]}");
    Some(output)
}

fn rules(argument: &str) -> Option<String> {
    let request: RuleRequest = nextjson::from_str(argument).ok()?;
    if request.limit == 0 {
        return None;
    }
    if let Some(needle) = request.needle {
        if request.limit > crate::portable::MAX_SEARCH {
            return None;
        }
        let found = crate::rule_index::search_window(
            &needle,
            request.offset,
            request.limit,
            request.refresh,
        )
        .ok()?;
        return rule_page(found.total, found.offset, found.total_matches, &found.rules);
    }
    let page = crate::rule_index::window(request.offset, request.limit, request.refresh).ok()?;
    rule_page(page.total, page.offset, page.total_matches, &page.rules)
}

fn latency(argument: &str) -> Option<String> {
    #[derive(NsonDeserialize)]
    struct Request {
        tag: String,
        url: String,
        timeout_ms: u64,
    }
    if argument.len() > 24 * 1024 {
        return None;
    }
    let request: Request = nextjson::from_str(argument).ok()?;
    let reply = match crate::engine_profile::latency(request.tag, request.url, request.timeout_ms) {
        Ok(ms) => nextjson::json!({"ms": ms}),
        Err(code) => nextjson::json!({"error": code}),
    };
    nextjson::to_string(&reply).ok()
}

pub(crate) fn query(command: &str, argument: &str) -> Option<String> {
    match command {
        "speed-tags" => speed::tags(argument),
        "discard-speed-tags" => speed::discard_tags(),
        "speed-prepare" => speed::prepare(argument),
        "speed-run" => speed::run(argument),
        "speed-cancel" => speed::cancel(argument),
        "latency" => latency(argument),
        "status" => status(),
        "rules" => rules(argument),
        "discard-rules" => {
            crate::rule_index::invalidate();
            Some(String::new())
        }
        "connections" if argument.starts_with("window:") => {
            let offset = argument.strip_prefix("window:")?.parse::<u32>().ok()?;
            let mut all = corduit::engine::global_tracker().get_all();
            let total = all.len();
            let (first, rows) = crate::diagnostics::select(&mut all, offset);
            PAGES.lock().read_with_prefix(
                &format!(r#"{{"offset":{first},"total":{total},"rows":["#),
                || Some(rows.iter().rev().cloned().collect()),
                |row| encode_connection(row),
            )
        }
        "connections" => PAGES.lock().read(
            argument,
            || Some(corduit::engine::global_tracker().get_all()),
            |row| encode_connection(row),
        ),
        "discard" => {
            PAGES.lock().discard();
            Some(String::new())
        }
        "close" if !argument.is_empty() => {
            corduit::api::close_active_connection(argument.to_owned())
                .ok()
                .map(|closed| closed.to_string())
        }
        "close-all" if argument.is_empty() => corduit::api::close_all_connections()
            .ok()
            .map(|_| "true".into()),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn distinguish_window_requests_from_unicode_searches() {
        let request: RuleRequest =
            nextjson::from_str(r#"{"offset":200,"limit":200,"refresh":false,"needle":null}"#)
                .unwrap();
        assert_eq!(
            (request.offset, request.limit, request.needle),
            (200, 200, None)
        );
        let search: RuleRequest =
            nextjson::from_str(r#"{"offset":0,"limit":500,"refresh":false,"needle":"线路\"A"}"#)
                .unwrap();
        assert_eq!(search.needle.as_deref(), Some("线路\"A"));
    }

    #[test]
    fn rule_pages_preserve_live_counts_and_bound_encoded_bytes() {
        #[derive(NsonDeserialize)]
        struct Hit {
            payload: String,
            matched_count: String,
        }
        #[derive(NsonDeserialize)]
        struct Hits {
            total: u32,
            offset: u32,
            total_matches: String,
            rows: Vec<Hit>,
        }
        let mut rows = vec![
            crate::RuleDto {
                rule_type: "DOMAIN".into(),
                payload: "中文\"".repeat(20),
                outbound: "策略".into(),
                matched_count: u64::MAX,
            };
            200
        ];
        let encoded = rule_page(210, 10, u64::MAX, &rows).unwrap();
        assert!(encoded.len() <= PAGE_BYTES);
        let page: Hits = nextjson::from_str(&encoded).unwrap();
        assert_eq!((page.total, page.offset), (210, 10));
        assert_eq!(page.total_matches, u64::MAX.to_string());
        assert!(!page.rows.is_empty() && page.rows.len() < rows.len());
        assert_eq!(page.rows[0].payload, rows[0].payload);
        assert_eq!(page.rows[0].matched_count, u64::MAX.to_string());
        rows[0].payload = "a".repeat(PAGE_BYTES);
        assert!(rule_page(200, 0, 0, &rows).is_none());
        assert!(
            query(
                "rules",
                r#"{"offset":500,"limit":501,"refresh":false,"needle":"x"}"#
            )
            .is_none()
        );
    }

    #[derive(NsonDeserialize)]
    struct Row {
        host: String,
        upload_bytes: String,
    }

    #[derive(NsonDeserialize)]
    struct Page {
        rows: Vec<Row>,
        next: Option<String>,
    }

    #[test]
    fn reads_each_connection_once_and_rejects_stale_cursors() {
        let mut pages = Pages::new(r#"{"rows":["#);
        let mut rows = Vec::new();
        for n in 0..240 {
            rows.push(Arc::new(TrackedConnection::new(
                "mixed".into(),
                "DIRECT".into(),
                format!("节点-\"{n}\""),
                443,
                "tls".into(),
                "tcp".into(),
                "MATCH".into(),
                String::new(),
            )));
            rows.last().unwrap().add_upload(u64::MAX);
        }
        let mut hosts = std::collections::BTreeSet::new();
        let mut encoded = pages
            .read("", || Some(rows), |row| encode_connection(row))
            .unwrap();
        let mut count = 0;
        loop {
            count += 1;
            assert!(encoded.len() <= 24 * 1024);
            let page: Page = nextjson::from_str(&encoded).unwrap();
            for row in page.rows {
                assert_eq!(row.upload_bytes, u64::MAX.to_string());
                assert!(hosts.insert(row.host));
            }
            let Some(cursor) = page.next else { break };
            encoded = pages
                .read(&cursor, || panic!(), |row| encode_connection(row))
                .unwrap();
            assert!(pages.read(&cursor, || panic!(), |_| panic!()).is_none());
        }
        assert!(count > 1);
        assert_eq!(hosts.len(), 240);
    }

    #[test]
    fn a_missing_identifier_never_closes_all_connections() {
        assert!(query("close", "").is_none());
        assert!(query("close-all", "unexpected").is_none());
        assert!(query("unknown", "").is_none());
    }

    #[test]
    fn status_tracks_only_the_installed_configuration() {
        installed(corduit::crypto::hash::Sha256::digest(b"abc"));
        let sample = query("status", "").unwrap();
        assert!(
            sample.contains("ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        );
        assert!(sample.contains("\"direct_download\":\""));
        clear();
        assert!(FINGERPRINT.lock().is_empty());
    }
}
