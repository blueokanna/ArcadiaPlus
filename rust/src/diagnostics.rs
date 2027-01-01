use crate::{ActiveConnection, ConnectionWindowDto, DnsQuerySnapshot, LogWindowDto};
use corduit::engine::{TrackedConnection, global_tracker};
use std::sync::Arc;

const WINDOW: usize = 20;

fn start(offset: u32, len: usize) -> usize {
    (offset as usize).min(len.saturating_sub(1)) / WINDOW * WINDOW
}

pub(crate) fn dns(
    mut snapshot: recurse_x::observation::QuerySnapshot,
    offset: u32,
    query: &str,
    filter: &str,
) -> Result<DnsQuerySnapshot, String> {
    if query.len() > 2048 || !matches!(filter, "all" | "failed" | "cache") {
        return Err("Invalid DNS history filter".into());
    }
    let query = query.trim().to_ascii_lowercase();
    // Resolver events arrive oldest first. Apply the history limit *before*
    // filtering so a search cannot bring back entries outside the panel.
    let events = &mut snapshot.events;
    events.drain(..events.len().saturating_sub(80));
    events.retain(|row| {
        (filter != "cache" || row.from_cache)
            && (filter != "failed"
                || !matches!(row.outcome.as_str(), "NOERROR" | "NXDOMAIN" | "YXDOMAIN"))
            && (query.is_empty() || row.name.to_ascii_lowercase().contains(&query))
    });
    let matched = events.len();
    let first = start(offset, matched);
    events.truncate(matched - first);
    events.drain(..events.len().saturating_sub(WINDOW));
    Ok(DnsQuerySnapshot {
        offset: first as u32,
        matched: matched as u32,
        ..snapshot.into()
    })
}

pub(crate) fn connections(offset: u32) -> ConnectionWindowDto {
    connection_window(global_tracker().get_all(), offset)
}

// Partition cheap Arc handles. Only the visible range allocates strings or
// reads counters. A timestamp alone cannot order connections opened together.
fn connection_window(mut all: Vec<Arc<TrackedConnection>>, offset: u32) -> ConnectionWindowDto {
    let total = all.len();
    let (first, page) = select(&mut all, offset);
    ConnectionWindowDto {
        offset: first as u32,
        total: total as u32,
        rows: page
            .iter()
            .map(|row| ActiveConnection {
                id: row.id.clone(),
                inbound_tag: row.inbound_tag.clone(),
                outbound_tag: row.outbound_tag.clone(),
                host: row.host.clone(),
                destination_ip: row.destination_ip(),
                destination_port: row.destination_port,
                protocol: row.protocol.clone(),
                network: row.network.clone(),
                upload_bytes: row.get_upload(),
                download_bytes: row.get_download(),
                start_time: row.start_timestamp,
                rule: row.rule.clone(),
                rule_payload: row.rule_payload.clone(),
                process_name: row.process_name.clone(),
            })
            .collect(),
    }
}

pub(crate) fn select(
    all: &mut [Arc<TrackedConnection>],
    offset: u32,
) -> (usize, &[Arc<TrackedConnection>]) {
    let total = all.len();
    let first = start(offset, total);
    let compare = |a: &Arc<TrackedConnection>, b: &Arc<TrackedConnection>| {
        a.start_timestamp
            .cmp(&b.start_timestamp)
            .then_with(|| a.id.cmp(&b.id))
    };
    if first != 0 {
        all.select_nth_unstable_by(first, compare);
    }
    let tail = &mut all[first..];
    if tail.len() > WINDOW {
        tail.select_nth_unstable_by(WINDOW, compare);
    }
    let page = &mut tail[..WINDOW.min(total - first)];
    page.sort_unstable_by(compare);
    (first, page)
}

pub(crate) fn logs(
    mut lines: Vec<String>,
    diagnostics: Vec<String>,
    offset: u32,
    level: &str,
) -> Result<LogWindowDto, String> {
    let threshold = match level {
        "all" => 0,
        "info" => 1,
        "warn" => 2,
        "error" => 3,
        _ => return Err("Unknown log filter".into()),
    };
    if diagnostics.len() > 32 || diagnostics.iter().any(|line| line.len() > 8192) {
        return Err("Diagnostic buffer too large".into());
    }
    lines.extend(diagnostics);
    lines.sort();
    let excess = lines.len().saturating_sub(1000);
    lines.drain(..excess);
    if threshold != 0 {
        lines.retain(|line| {
            let severity = match line.split_once("] [").and_then(|(_, s)| s.split_once(']')) {
                Some(("ERROR", _)) => 3,
                Some(("WARN", _)) => 2,
                Some(("INFO", _)) => 1,
                _ => 0,
            };
            severity >= threshold
        });
    }
    let total = lines.len();
    let first = start(offset, total);
    let end = total - first;
    Ok(LogWindowDto {
        total: total as u32,
        offset: first as u32,
        lines: lines.drain(end.saturating_sub(WINDOW)..end).collect(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn dns_filters_within_history_and_keeps_global_counters() {
        use recurse_x::observation::{QueryEvent, QuerySnapshot};
        let snapshot = QuerySnapshot {
            total: 190,
            dropped: 3,
            events: (0..100)
                .map(|id| QueryEvent {
                    id,
                    completed_at_ms: id,
                    name: format!("N{id}.Example"),
                    rr_type: "AAAA".into(),
                    path: "recursive".into(),
                    answers: vec![],
                    outcome: if id == 52 { "Timeout" } else { "NXDOMAIN" }.into(),
                    from_cache: id % 2 == 0,
                    stale: false,
                    elapsed_us: 0,
                    truncated: false,
                })
                .collect(),
        };
        let page = dns(snapshot.clone(), 20, "EXAMPLE", "cache").unwrap();
        assert_eq!(
            (page.total, page.dropped, page.matched, page.offset),
            (190, 3, 40, 20)
        );
        assert_eq!(
            (page.events.len(), page.events[0].id, page.events[19].id),
            (20, 20, 58)
        );
        let failed = dns(snapshot.clone(), u32::MAX, "n5", "failed").unwrap();
        assert_eq!(
            (failed.matched, failed.offset, failed.events[0].id),
            (1, 0, 52)
        );
        assert!(dns(snapshot, 0, "n1.", "all").unwrap().events.is_empty());
    }

    #[test]
    fn connection_pages_cover_each_handle_once_and_clamp_after_closures() {
        let mut rows = (0..103)
            .map(|i| {
                Arc::new(TrackedConnection::new(
                    "mixed".into(),
                    "DIRECT".into(),
                    format!("{i}.example"),
                    443,
                    "tls".into(),
                    "tcp".into(),
                    "MATCH".into(),
                    String::new(),
                ))
            })
            .collect::<Vec<_>>();
        let mut seen = std::collections::HashSet::new();
        for offset in (0..103).step_by(20) {
            rows.reverse();
            let page = connection_window(rows.clone(), offset);
            assert_eq!((page.offset, page.total), (offset, 103));
            assert!(page.rows.len() <= WINDOW);
            for row in page.rows {
                assert!(seen.insert(row.id));
            }
        }
        assert_eq!(seen.len(), 103);
        rows.truncate(20);
        assert_eq!(connection_window(rows, u32::MAX).offset, 0);
        assert!(connection_window(vec![], u32::MAX).rows.is_empty());
    }

    #[test]
    fn logs_filter_before_paging_and_keep_chronological_order() {
        let rows = (0..45)
            .map(|i| format!("[{i:02}] [WARN] message"))
            .collect::<Vec<_>>();
        let head = logs(
            rows.clone(),
            vec!["[99] [INFO] ERROR in body".into()],
            0,
            "warn",
        )
        .unwrap();
        assert_eq!(head.total, 45);
        assert_eq!(head.lines, rows[25..]);
        let end = logs(rows.clone(), vec![], u32::MAX, "all").unwrap();
        assert_eq!(end.lines, rows[..5]);
        assert_eq!(end.offset, 40);
        assert!(logs(rows, vec![], 0, "error").unwrap().lines.is_empty());
    }
}
