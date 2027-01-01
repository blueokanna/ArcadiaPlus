#[derive(Clone, Copy, Default)]
pub struct Spring {
    pub value: f32,
    velocity: f32,
}

impl Spring {
    pub fn at(value: f32) -> Self {
        Self {
            value,
            velocity: 0.0,
        }
    }

    pub fn step(&mut self, target: f32, seconds: f32, response: f32, reduced: bool) -> bool {
        let displacement = self.value - target;
        if reduced || seconds >= 0.7 || (displacement.abs() < 0.0003 && self.velocity.abs() < 0.004)
        {
            *self = Self::at(target);
            return false;
        }
        let combined = self.velocity + response * displacement;
        let decay = (-response * seconds).exp();
        self.value = target + (displacement + combined * seconds) * decay;
        self.velocity = (self.velocity - response * combined * seconds) * decay;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::Spring;

    #[test]
    fn spring_is_invariant_to_frame_rate_and_can_snap_for_accessibility() {
        let mut slow = Spring::default();
        let mut fast = slow;
        for _ in 0..6 {
            slow.step(1.0, 1.0 / 60.0, 19.0, false);
        }
        for _ in 0..12 {
            fast.step(1.0, 1.0 / 120.0, 19.0, false);
        }
        assert!((slow.value - fast.value).abs() < 0.00001);
        assert!(!slow.step(0.0, 0.0, 19.0, true));
        assert_eq!(slow.value, 0.0);
    }
}
