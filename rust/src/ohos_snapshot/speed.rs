//! Keep the probe in the VPN process so both dial paths use its protected
//! sockets. A request can be cancelled before its NAPI worker starts.
use corduit::common::CancellationToken;
use parking_lot::Mutex;
use tzcraft::Duration;

use crate::clock::MonotonicInstant;
use crate::portable::pages::{PAGE_BYTES, Pages};

const PREPARE_TTL: Duration = Duration::from_seconds(10);

struct Probe {
    tag: Option<String>,
    cancel: CancellationToken,
    expires_at: MonotonicInstant,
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
            .is_some_and(|p| p.started || MonotonicInstant::now() < p.expires_at)
        {
            return None;
        }
        self.sequence = self.sequence.checked_add(1)?;
        self.probe = Some(Probe {
            tag,
            cancel: CancellationToken::new(),
            expires_at: MonotonicInstant::after(PREPARE_TTL),
            started: false,
        });
        Some(self.sequence.to_string())
    }

    fn begin(&mut self, id: u64) -> Option<(Option<String>, CancellationToken)> {
        let probe = self.probe.as_mut()?;
        if self.sequence != id || probe.started || probe.expires_at <= MonotonicInstant::now() {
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

static TAGS: Mutex<Pages<String>> = Mutex::new(Pages::new(r#"{"tags":["#));

fn tag_page(
    pages: &mut Pages<String>,
    cursor: &str,
    load: impl FnOnce() -> Option<Vec<String>>,
) -> Option<String> {
    pages.read(
        cursor,
        || {
            let mut tags = load()?;
            tags.reverse();
            Some(tags)
        },
        |tag| {
            if tag.len() >= PAGE_BYTES {
                return None;
            }
            nextjson::to_string(tag).ok()
        },
    )
}

pub(super) fn tags(cursor: &str) -> Option<String> {
    tag_page(&mut TAGS.lock(), cursor, || {
        corduit::api::speed_proxy_tags().ok()
    })
}

pub(super) fn discard_tags() -> Option<String> {
    TAGS.lock().discard();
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
    fn expired_preparation_can_be_replaced_without_dispatching_the_old_probe() {
        let mut slot = Slot::default();
        let expired = slot.reserve(None).unwrap().parse().unwrap();
        slot.probe.as_mut().unwrap().expires_at = MonotonicInstant::now();
        assert!(slot.begin(expired).is_none());

        let replacement = slot.reserve(None).unwrap().parse().unwrap();
        assert_ne!(replacement, expired);
        assert!(slot.begin(expired).is_none());
        assert!(slot.begin(replacement).is_some());
    }

    #[test]
    fn speed_tag_pages_preserve_order_and_reject_stale_cursors() {
        let tags: Vec<_> = (0..4000).map(|i| format!("链路 {i} \"A\"")).collect();
        let mut pages = Pages::new(r#"{"tags":["#);
        let mut page = tag_page(&mut pages, "", || Some(tags.clone())).unwrap();
        let mut decoded = Vec::new();
        let mut count = 0;
        loop {
            count += 1;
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
            page = tag_page(&mut pages, next, || panic!()).unwrap();
            assert!(tag_page(&mut pages, next, || panic!()).is_none());
        }
        assert!(count > 2);
        assert_eq!(decoded, tags);
        assert!(tag_page(&mut pages, "", || Some(vec!["a".repeat(PAGE_BYTES)])).is_none());
    }
}
