//! Single-use cursors for bounded JSON messages between the VPN and its UI.
use super::alloc::{string::String, vec::Vec};
use core::fmt::Write;

pub const PAGE_BYTES: usize = 24 * 1024;
// Include a possible comma, a 20-digit u64 cursor and the closing delimiters.
const TRAILER_BYTES: usize = 1 + r#"],"next":"18446744073709551615"}"#.len();

pub struct Pages<T> {
    prefix: &'static str,
    pending: Vec<T>,
    sequence: u64,
}

impl<T> Pages<T> {
    pub const fn new(prefix: &'static str) -> Self {
        Self {
            prefix,
            pending: Vec::new(),
            sequence: 0,
        }
    }

    pub fn discard(&mut self) {
        self.pending = Vec::new();
    }

    /// Pop from the end so sent rows are freed immediately. Callers that need
    /// source order reverse their input once, before returning it from `load`.
    pub fn read(
        &mut self,
        cursor: &str,
        load: impl FnOnce() -> Option<Vec<T>>,
        encode: impl Fn(&T) -> Option<String>,
    ) -> Option<String> {
        let mut pending = if cursor.is_empty() {
            // A replacement must release the previous snapshot even if loading fails.
            self.discard();
            load()?
        } else {
            if self.pending.is_empty() || cursor.parse::<u64>().ok()? != self.sequence {
                return None;
            }
            core::mem::take(&mut self.pending)
        };
        // Keep the rows local until the entire page succeeds. A partial encoding
        // failure invalidates the consumed cursor and drops all remaining rows.
        let mut output = String::from(self.prefix);
        while let Some(row) = pending.last() {
            let encoded = encode(row)?;
            let first = output.len() == self.prefix.len();
            if output.len() + encoded.len() + TRAILER_BYTES > PAGE_BYTES {
                if first {
                    return None;
                }
                self.sequence = self.sequence.checked_add(1)?;
                write!(output, "],\"next\":\"{}\"}}", self.sequence).ok()?;
                self.pending = pending;
                return Some(output);
            }
            if !first {
                output.push(',');
            }
            output.push_str(&encoded);
            pending.pop();
        }
        output.push_str("]}");
        Some(output)
    }
}

#[cfg(test)]
mod tests {
    use super::super::alloc::{rc::Rc, vec};
    use super::*;

    #[test]
    fn failed_replacement_drops_old_rows_before_loading() {
        let mut pages = Pages::new(r#"{"tags":["#);
        let row = Rc::new("x".repeat(PAGE_BYTES / 2));
        pages
            .read("", || Some(vec![row.clone(); 2]), |s| Some((**s).clone()))
            .unwrap();
        assert_eq!(Rc::strong_count(&row), 2);
        assert!(
            pages
                .read(
                    "",
                    || {
                        assert_eq!(Rc::strong_count(&row), 1);
                        None
                    },
                    |_| panic!()
                )
                .is_none()
        );
        assert!(pages.read("1", || panic!(), |_| panic!()).is_none());
        assert_eq!(pages.pending.capacity(), 0);
    }

    #[test]
    fn failed_encoding_consumes_only_the_current_cursor() {
        let mut pages = Pages::new(r#"{"rows":["#);
        pages
            .read(
                "",
                || Some(vec![1, 2, 3]),
                |_| Some("1".repeat(PAGE_BYTES / 2)),
            )
            .unwrap();
        assert!(pages.read("2", || panic!(), |_| panic!()).is_none());
        assert!(
            pages
                .read("1", || panic!(), |&row| (row == 2).then(|| "2".into()))
                .is_none()
        );
        assert!(pages.read("1", || panic!(), |_| panic!()).is_none());
        assert_eq!(pages.pending.capacity(), 0);
    }

    #[test]
    fn pages_bound_the_largest_cursor_and_never_recycle_it() {
        let mut pages = Pages::new(r#"{"rows":["#);
        pages.sequence = u64::MAX - 1;
        let width = PAGE_BYTES - pages.prefix.len() - TRAILER_BYTES;
        let encoded = pages
            .read("", || Some(vec![(); 2]), |_| Some("1".repeat(width)))
            .unwrap();
        assert!(encoded.len() <= PAGE_BYTES);
        assert!(encoded.ends_with(r#"],"next":"18446744073709551615"}"#));
        assert!(
            pages
                .read("", || Some(vec![(); 2]), |_| Some("1".repeat(width)))
                .is_none()
        );
        assert!(pages.pending.is_empty());
        assert!(
            pages
                .read("", || Some(vec![()]), |_| Some("1".repeat(PAGE_BYTES)))
                .is_none()
        );
        assert_eq!(
            pages.read("", || Some(vec![]), |_| panic!()).unwrap(),
            r#"{"rows":[]}"#
        );
    }
}
