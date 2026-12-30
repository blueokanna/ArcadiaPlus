//! Keep the probe in the VPN process so both dial paths use its protected
//! sockets. A request can be cancelled before its NAPI worker starts.
use super::PAGE_BYTES;
use corduit::common::CancellationToken;
use parking_lot::Mutex;
use std::time::{Duration, Instant};

struct Probe {
    tag: Option<String>,
    cancel: CancellationToken,
    prepared: Instant,
    started: bool,
}

#[derive(Default)]
struct Slot {
    sequence: u64,
    probe: Option<Probe>,
}

impl Slot {
    fn reserve(&mut self, tag: Option<String>) -> Option<String> {
        if self
            .probe
            .as_ref()
            .is_some_and(|p| p.started || p.prepared.elapsed() < Duration::from_secs(10))
        {
            return None;
        }
        self.sequence = self.sequence.checked_add(1)?;
        self.probe = Some(Probe {
            tag,
            cancel: CancellationToken::new(),
            prepared: Instant::now(),
            started: false,
        });
        Some(self.sequence.to_string())
    }

    fn begin(&mut self, id: u64) -> Option<(Option<String>, CancellationToken)> {
        let probe = self.probe.as_mut()?;
        if self.sequence != id
            || probe.started
            || probe.prepared.elapsed() >= Duration::from_secs(10)
        {
            return None;
        }
        probe.started = true;
        Some((probe.tag.take(), probe.cancel.clone()))
    }

    fn remove(&mut self, id: u64) -> Option<Probe> {
        if self.sequence != id {
            return None;
        }
        self.probe.take()
    }
}

static SLOT: Mutex<Slot> = Mutex::new(Slot {
    sequence: 0,
    probe: None,
});

pub(super) fn prepare(argument: &str) -> Option<String> {
    if argument.len() > PAGE_BYTES {
        return None;
    }
    let tag: Option<String> = nextjson::from_str(argument).ok()?;
    if tag.as_deref().is_some_and(|tag| tag.trim().is_empty()) {
        return None;
    }
    SLOT.lock().reserve(tag)
}

pub(super) fn cancel(argument: &str) -> Option<String> {
    let probe = SLOT.lock().remove(argument.parse().ok()?);
    if let Some(probe) = probe {
        probe.cancel.cancel();
    }
    Some("true".into())
}

pub(super) fn clear() {
    let probe = SLOT.lock().probe.take();
    if let Some(probe) = probe {
        probe.cancel.cancel();
    }
    discard_tags();
}

pub(super) fn run(argument: &str) -> Option<String> {
    struct Running(u64);
    impl Drop for Running {
        fn drop(&mut self) {
            SLOT.lock().remove(self.0);
        }
    }
    let id = argument.parse().ok()?;
    let (tag, cancel) = SLOT.lock().begin(id)?;
    let _running = Running(id);
    let measurement = corduit::api::measure_speed(tag.as_deref(), &cancel).ok()?;
    let result = nextjson::to_string(&measurement).ok()?;
    (result.len() <= PAGE_BYTES && !cancel.is_cancelled()).then_some(result)
}

// A single-use cursor keeps provider updates from splicing two snapshots.
struct Tags {
    sequence: u64,
    pending: Vec<String>,
}
static TAGS: Mutex<Tags> = Mutex::new(Tags {
    sequence: 0,
    pending: Vec::new(),
});

impl Tags {
    fn page(&mut self, cursor: &str, load: impl FnOnce() -> Option<Vec<String>>) -> Option<String> {
        if cursor.is_empty() {
            self.pending = load()?;
            self.pending.reverse();
        } else if self.pending.is_empty() || cursor.parse::<u64>().ok()? != self.sequence {
            return None;
        }
        let mut output = String::from("{\"tags\":[");
        let mut first = true;
        while let Some(tag) = self.pending.last() {
            let encoded = nextjson::to_string(tag).ok()?;
            if output.len() + encoded.len() + 40 > PAGE_BYTES {
                if first {
                    self.pending = Vec::new();
                    return None;
                }
                break;
            }
            if !first {
                output.push(',');
            }
            first = false;
            output.push_str(&encoded);
            self.pending.pop();
        }
        if self.pending.is_empty() {
            self.pending = Vec::new();
            output.push_str("]}");
        } else {
            self.sequence = self.sequence.wrapping_add(1);
            output.push_str(&format!("],\"next\":\"{}\"}}", self.sequence));
        }
        Some(output)
    }
}

pub(super) fn tags(cursor: &str) -> Option<String> {
    TAGS.lock()
        .page(cursor, || corduit::api::speed_proxy_tags().ok())
}

pub(super) fn discard_tags() -> Option<String> {
    TAGS.lock().pending = Vec::new();
    Some(String::new())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cancellation_before_dispatch_and_after_replacement_stays_local() {
        let mut slot = Slot::default();
        let old = slot.reserve(None).unwrap().parse().unwrap();
        slot.remove(old).unwrap().cancel.cancel();
        assert!(slot.begin(old).is_none());
        let current = slot.reserve(Some("edge".into())).unwrap().parse().unwrap();
        let (tag, token) = slot.begin(current).unwrap();
        assert_eq!(tag.as_deref(), Some("edge"));
        assert!(slot.begin(current).is_none());
        assert!(slot.reserve(None).is_none());
        assert!(slot.remove(old).is_none());
        assert!(!token.is_cancelled());
        slot.remove(current).unwrap().cancel.cancel();
        assert!(token.is_cancelled());
    }

    #[test]
    fn speed_tag_pages_preserve_order_and_reject_stale_cursors() {
        let tags: Vec<_> = (0..4000).map(|i| format!("链路 {i} \"A\"")).collect();
        let mut pages = Tags {
            sequence: 0,
            pending: Vec::new(),
        };
        let mut page = pages.page("", || Some(tags.clone())).unwrap();
        let mut decoded = Vec::new();
        loop {
            assert!(page.len() <= PAGE_BYTES);
            let value: nextjson::Value = nextjson::from_str(&page).unwrap();
            decoded.extend(
                value
                    .get("tags")
                    .unwrap()
                    .as_array()
                    .unwrap()
                    .iter()
                    .map(|t| t.as_str().unwrap().to_owned()),
            );
            let Some(next) = value.get("next").and_then(nextjson::Value::as_str) else {
                break;
            };
            page = pages.page(next, || panic!()).unwrap();
            assert!(pages.page(next, || panic!()).is_none());
        }
        assert!(pages.sequence > 1);
        assert_eq!(decoded, tags);
        assert_eq!(pages.pending.capacity(), 0);
    }
}
