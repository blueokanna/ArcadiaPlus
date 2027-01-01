//! Monotonic scheduling with tzcraft durations. Tokio supplies the clock
//! and timer so deadlines are independent of UTC clock adjustments.

use std::sync::LazyLock;

use tzcraft::Duration;

static ORIGIN: LazyLock<tokio::time::Instant> = LazyLock::new(tokio::time::Instant::now);

/// A point on the process's monotonic clock, measured from a shared origin.
#[derive(Clone, Copy, Debug, Eq, Ord, PartialEq, PartialOrd)]
pub struct MonotonicInstant(Duration);

impl MonotonicInstant {
    pub fn now() -> Self {
        Self(Duration::from_std(ORIGIN.elapsed()))
    }

    /// Creates a deadline for a known-valid delay. Panics if the delay is negative
    /// or outside the clock's range.
    pub fn after(delay: Duration) -> Self {
        Self::now()
            .checked_add(delay)
            .expect("delay fits the monotonic clock")
    }

    /// Returns `None` for negative delays or deadlines outside the clock's range.
    pub fn checked_add(self, delay: Duration) -> Option<Self> {
        if delay.is_negative() {
            return None;
        }
        let offset = self.0.checked_add(delay).ok()?;
        ORIGIN.checked_add(offset.to_std().ok()?)?;
        Some(Self(offset))
    }

    pub fn elapsed(self) -> Duration {
        Self::now().saturating_duration_since(self)
    }

    pub fn saturating_duration_since(self, earlier: Self) -> Duration {
        self.0.saturating_sub(earlier.0).max(Duration::ZERO)
    }

    pub(crate) async fn sleep_until(self) {
        let offset = self.0.to_std().expect("deadline fits the monotonic clock");
        tokio::time::sleep_until(*ORIGIN + offset).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn clock_preserves_submillisecond_delays_and_rejects_out_of_range_deadlines() {
        let start = MonotonicInstant::now();
        let delay = Duration::from_micros(250);
        let deadline = start.checked_add(delay).unwrap();
        assert_eq!(deadline.saturating_duration_since(start), delay);
        assert_eq!(start.saturating_duration_since(deadline), Duration::ZERO);
        assert!(start.checked_add(Duration::from_nanos(-1)).is_none());
        assert!(start.checked_add(Duration::MAX).is_none());
    }
}
