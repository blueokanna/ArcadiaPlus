//! A windowed view over the engine's rule table.
//!
//! `corduit::api::get_rules()` builds the whole table in one call — every
//! rule, its payload and its live hit count — and hands it across the FFI
//! boundary as a single message. A profile with an inline ACL list makes that
//! message tens of thousands of entries long, and its decode runs on the
//! Flutter UI isolate: the frame that receives it stalls for as long as the
//! decode takes, which is the "rule diagnostics freezes the app" report this
//! module exists to remove.
//!
//! Nothing about a diagnostic table needs every row at once, so the bridge
//! keeps one snapshot and serves windows and searches from it. The snapshot
//! is the *engine's* table, not a copy of a copy: it is refreshed when it is
//! older than [`SNAPSHOT_TTL`] or when the screen asks for a refresh, which is
//! also how a rule that starts firing while the screen is open becomes
//! visible.

use corduit as engine;
use parking_lot::Mutex;
use tzcraft::Duration;

use crate::clock::MonotonicInstant;
use crate::portable::{self, contains_folded};
use crate::types::{RuleDto, RuleSearchResultDto, RuleWindowDto};

const SNAPSHOT_TTL: Duration = Duration::from_seconds(5);

struct Snapshot {
    expires_at: MonotonicInstant,
    rules: Vec<engine::RuleDto>,
    total_matches: u64,
    // Only one query per snapshot. Store indices, never duplicate rule text.
    search: Option<(String, Vec<u32>)>,
}

impl Snapshot {
    fn new(rules: Vec<engine::RuleDto>) -> Self {
        let expires_at = MonotonicInstant::after(SNAPSHOT_TTL);
        if let Ok(runtime) = tokio::runtime::Handle::try_current() {
            runtime.spawn(async move {
                expires_at.sleep_until().await;
                let mut current = SNAPSHOT.lock();
                if current
                    .as_ref()
                    .is_some_and(|s| s.expires_at <= MonotonicInstant::now())
                {
                    *current = None;
                }
            });
        }
        Self {
            expires_at,
            total_matches: total_matches(&rules),
            search: None,
            rules,
        }
    }

    fn search_window(&mut self, needle: &str, offset: u32, limit: u32) -> RuleWindowDto {
        let query = needle.trim().to_lowercase();
        if self.search.as_ref().is_none_or(|(key, _)| key != &query) {
            let indices = if query.is_empty() {
                Vec::new()
            } else {
                self.rules
                    .iter()
                    .enumerate()
                    .filter(|(_, row)| matches(row, &query))
                    .map(|(i, _)| i as u32)
                    .collect()
            };
            self.search = Some((query, indices));
        }
        let indices = &self.search.as_ref().unwrap().1;
        let (total, offset, window) = portable::window(indices, offset, limit);
        RuleWindowDto {
            total,
            offset,
            total_matches: self.total_matches,
            rules: window
                .iter()
                .map(|&i| RuleDto::from(&self.rules[i as usize]))
                .collect(),
        }
    }
}

/// Only diagnostics take this lock. Serialising refresh and projection keeps
/// concurrent searches from retaining several full tables during a reload.
static SNAPSHOT: Mutex<Option<Snapshot>> = Mutex::new(None);

pub(crate) fn invalidate() {
    *SNAPSHOT.lock() = None;
}

fn with_snapshot<T>(force: bool, project: impl FnOnce(&mut Snapshot) -> T) -> Result<T, String> {
    let mut slot = SNAPSHOT.lock();
    if !force
        && let Some(current) = slot.as_mut()
        && MonotonicInstant::now() < current.expires_at
    {
        return Ok(project(current));
    }
    *slot = None;
    Ok(project(
        slot.insert(Snapshot::new(engine::api::get_rules()?)),
    ))
}

/// Rules `offset..offset + limit` of the engine's table, with the total so a
/// screen can render its own paging state.
///
/// `refresh` bypasses the snapshot, which is what the screen's refresh action
/// and its pull-to-refresh pass: a diagnostic table that cannot be made to
/// re-read the engine is a screenshot, not a diagnostic.
pub fn window(offset: u32, limit: u32, refresh: bool) -> Result<RuleWindowDto, String> {
    with_snapshot(refresh, |snapshot| {
        let (total, offset, slice) = slice(&snapshot.rules, offset, limit);
        RuleWindowDto {
            total,
            offset,
            total_matches: snapshot.total_matches,
            rules: slice,
        }
    })
}

pub fn search_window(
    needle: &str,
    offset: u32,
    limit: u32,
    refresh: bool,
) -> Result<RuleWindowDto, String> {
    with_snapshot(refresh, |snapshot| {
        snapshot.search_window(needle, offset, limit)
    })
}

/// Case-insensitive substring match over type, payload and outbound.
///
/// The scan runs on the snapshot in Rust, so only the matches cross the
/// boundary: a query that matches every rule costs one bounded message, not
/// the whole table again.
pub fn search(needle: &str, limit: u32) -> Result<RuleSearchResultDto, String> {
    with_snapshot(false, |snapshot| {
        let (matched, truncated, hits) = find(&snapshot.rules, needle, limit);
        RuleSearchResultDto {
            matched,
            truncated,
            rules: hits,
        }
    })
}

/// The clamped slice `offset..offset + limit` of [rules].
///
/// Pure so the boundary arithmetic — an offset past the end, a limit larger
/// than the table, a table that shrank between two windows — is tested
/// without an engine: those are exactly the cases a scrolling screen walks
/// through.
fn slice(rules: &[engine::RuleDto], offset: u32, limit: u32) -> (u32, u32, Vec<RuleDto>) {
    let (total, offset, rows) = portable::window(rules, offset, limit);
    let window = rows.iter().map(RuleDto::from).collect();
    (total, offset, window)
}

/// Every rule matching [needle], with the total count and whether the
/// returned list was cut off.
///
/// An empty query matches nothing: a search box that answers the empty string
/// with the whole table is a slower way of not filtering.
fn find(rules: &[engine::RuleDto], needle: &str, limit: u32) -> (u32, bool, Vec<RuleDto>) {
    portable::search(rules, needle, limit, matches, |rule| RuleDto::from(rule))
}

/// Hit counts summed over the whole table.
///
/// Saturating: the sum of counters the engine itself saturates is not a
/// number anyone can act on, and wrapping would turn a long-running total
/// into a small one.
fn total_matches(rules: &[engine::RuleDto]) -> u64 {
    rules
        .iter()
        .fold(0u64, |sum, rule| sum.saturating_add(rule.matched_count))
}

fn matches(rule: &engine::RuleDto, query: &str) -> bool {
    contains_folded(&rule.rule_type, query)
        || contains_folded(&rule.payload, query)
        || contains_folded(&rule.outbound, query)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn rule(rule_type: &str, payload: &str, outbound: &str) -> engine::RuleDto {
        engine::RuleDto {
            rule_type: rule_type.to_string(),
            payload: payload.to_string(),
            outbound: outbound.to_string(),
            matched_count: 0,
        }
    }
    #[test]
    fn search_windows_reuse_only_the_latest_query_and_can_cross_5000() {
        let mut snapshot = Snapshot::new(
            (0..5023)
                .map(|i| rule("DOMAIN", &format!("edge-{i}"), "Proxy"))
                .collect(),
        );
        let page = snapshot.search_window("EDGe", 5000, 20);
        assert_eq!(
            (page.total, page.offset, page.rules.len()),
            (5023, 5000, 20)
        );
        assert_eq!(page.rules[0].payload, "edge-5000");
        assert_eq!(snapshot.search_window("edge", 5020, 20).rules.len(), 3);
        assert_eq!(snapshot.search_window("edge-5022", 20, 20).offset, 1);
        assert_eq!(snapshot.search_window("  ", 0, 20).total, 0);
    }
    fn table() -> Vec<engine::RuleDto> {
        vec![
            rule("DOMAIN-SUFFIX", "github.com", "Proxy"),
            rule("DOMAIN", "example.org", "DIRECT"),
            rule("IP-CIDR", "10.0.0.0/8", "DIRECT"),
            rule("MATCH", "", "Proxy"),
        ]
    }

    #[test]
    fn idle_diagnostics_release_the_table_after_its_lifetime() {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_time()
            .build()
            .unwrap();
        runtime.block_on(async {
            crate::api::run(|| {
                *SNAPSHOT.lock() = Some(Snapshot::new(table()));
                Ok::<_, String>(())
            })
            .await
            .unwrap();
            assert_eq!(SNAPSHOT.lock().as_ref().unwrap().rules.len(), 4);
            let deadline =
                MonotonicInstant::after(SNAPSHOT_TTL.saturating_add(Duration::from_seconds(2)));
            while SNAPSHOT.lock().is_some() {
                assert!(
                    MonotonicInstant::now() < deadline,
                    "an idle diagnostics table must be released"
                );
                MonotonicInstant::after(Duration::from_millis(25))
                    .sleep_until()
                    .await;
            }
        });
    }

    #[test]
    fn a_window_is_clamped_to_the_table() {
        let rules = table();

        let (total, offset, window) = slice(&rules, 0, 2);
        assert_eq!((total, offset), (4, 0));
        assert_eq!(window.len(), 2);
        assert_eq!(window[1].payload, "example.org");

        // Past the end: an empty window, still with the true total.
        let (total, offset, window) = slice(&rules, 99, 10);
        assert_eq!((total, offset), (4, 4));
        assert!(window.is_empty());

        // A limit of zero is a caller mistake, not an empty page.
        let (_, _, window) = slice(&rules, 1, 0);
        assert_eq!(window.len(), 1);
        assert_eq!(window[0].payload, "example.org");
    }

    #[test]
    fn hit_counts_are_summed_with_saturation() {
        let mut rules = table();
        rules[0].matched_count = 2;
        rules[1].matched_count = 3;
        assert_eq!(total_matches(&rules), 5);

        rules[2].matched_count = u64::MAX;
        assert_eq!(total_matches(&rules), u64::MAX);
    }

    #[test]
    fn search_is_case_insensitive_and_bounded() {
        let rules = table();

        let (matched, truncated, hits) = find(&rules, "PROXY", 10);
        assert_eq!(matched, 2);
        assert!(!truncated);
        assert_eq!(hits.len(), 2);

        let (matched, truncated, hits) = find(&rules, "direct", 1);
        assert_eq!(matched, 2);
        assert!(truncated);
        assert_eq!(hits.len(), 1);

        let (matched, _, hits) = find(&rules, "  ", 10);
        assert_eq!(matched, 0);
        assert!(hits.is_empty());
    }

    #[test]
    fn matching_covers_type_payload_and_outbound() {
        let candidate = rule("DOMAIN-SUFFIX", "GitHub.com", "Proxy");
        assert!(matches(&candidate, "github"));
        assert!(matches(&candidate, "proxy"));
        assert!(matches(&candidate, "domain-suffix"));
        assert!(!matches(&candidate, "baidu"));
    }

    #[test]
    fn folding_is_case_insensitive_in_both_scripts() {
        // ASCII takes the allocating-free path.
        assert!(contains_folded("Proxy", "proxy"));
        assert!(contains_folded("DOMAIN-SUFFIX", "suffix"));
        assert!(!contains_folded("Proxy", "direct"));
        assert!(!contains_folded("abc", "abcd"));
        assert!(contains_folded("Café", &"CAFÉ".to_lowercase()));
        assert!(contains_folded("例子.中国", "例子"));
        assert!(!contains_folded("例子.中国", "baidu"));
    }
}
