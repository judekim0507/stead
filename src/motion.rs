//! A critically damped spring: interruptible motion that never overshoots.
//! Retargeting mid-flight keeps the current velocity, so a glide that
//! changes its mind bends instead of restarting.

#[derive(Clone, Copy)]
pub struct Spring {
    pub value: f32,
    velocity: f32,
    target: f32,
    /// Stiffness in rad/s; the motion is ~95% there after `4.7 / omega` s.
    omega: f32,
    /// Closer than this, and slower, it comes to rest.
    rest: f32,
}

impl Spring {
    pub fn new(value: f32, omega: f32) -> Self {
        Self {
            value,
            velocity: 0.,
            target: value,
            omega,
            rest: 0.01,
        }
    }

    /// Comes to rest only within `rest` (for values in large units).
    pub fn with_rest(mut self, rest: f32) -> Self {
        self.rest = rest;
        self
    }

    pub fn velocity(&self) -> f32 {
        self.velocity
    }

    /// Hands the motion a speed to carry, as a flick does on release.
    pub fn set_velocity(&mut self, velocity: f32) {
        self.velocity = velocity;
    }

    /// Changes the stiffness, keeping the motion under way: an opening and a
    /// closing need not take the same time.
    pub fn set_omega(&mut self, omega: f32) {
        self.omega = omega;
    }

    pub fn set(&mut self, target: f32) {
        self.target = target;
    }

    pub fn target(&self) -> f32 {
        self.target
    }

    /// Jumps to `value` with no motion.
    pub fn snap(&mut self, value: f32) {
        self.value = value;
        self.target = value;
        self.velocity = 0.;
    }

    /// Advances by `dt` seconds (the exact solution, so any frame rate gives
    /// the same curve). Returns whether it is still moving.
    pub fn step(&mut self, dt: f32) -> bool {
        let x = self.value - self.target;
        if x.abs() < self.rest && self.velocity.abs() < self.rest {
            self.snap(self.target);
            return false;
        }
        let w = self.omega;
        let decay = (-w * dt).exp();
        let c = self.velocity + w * x;
        self.value = self.target + (x + c * dt) * decay;
        self.velocity = (c - w * (x + c * dt)) * decay;
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn settles_without_overshoot() {
        let mut s = Spring::new(0., 30.);
        s.set(100.);
        let mut steps = 0;
        while s.step(1. / 120.) {
            assert!(s.value <= 100.0001, "{}", s.value);
            steps += 1;
            assert!(steps < 240);
        }
        assert_eq!(s.value, 100.);
    }
}
