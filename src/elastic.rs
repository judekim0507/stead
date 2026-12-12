//! A vertical scroller that behaves like AppKit's `NSScrollView`.
//!
//! The native feel comes from AppKit itself: trackpad deltas, and the
//! momentum it synthesizes after the fingers lift, arrive as ordinary scroll
//! events (GPUI reports momentum as `Moved` after the gesture's `Ended`).
//! GPUI's own scroller clamps at the ends; this adds AppKit's elastic edge.
//!
//! Constants are AppKit's, as measured against a native `NSScrollView` with
//! synthesized trackpad events in longbridge/gpui-kit#3500:
//! - Stretch follows AppKit's hyperbolic curve with coefficient 0.075 (7 px
//!   for 100 px of travel past the end of a 300 px viewport), eased into a
//!   36 px maximum, the most Finder ever stretches.
//! - A released or struck edge returns as `(x + 0.31·v·t)·e^(-12.5t)`, the
//!   constants of `_NSElasticDeltaForTimeDelta`: no oscillation, halving in
//!   55 ms when released still; a 1500 px/s fling peaks ≈14 px ≈80 ms in.
//! - A fling strikes the edge once per gesture; the rest of its momentum is
//!   spent, so the edge never bounces again on its own.
//! - Fling speed is read over the last 50 ms, since a slow frame can hand
//!   over several packets at once.
//! - Mouse wheels (line deltas) only scroll, as in AppKit.

use std::{collections::VecDeque, time::Instant};

use gpui::{ScrollWheelEvent, TouchPhase, px};

const HYPERBOLIC_COEFFICIENT: f32 = 0.075;
const MAX_STRETCH: f32 = 36.;
const RETURN_RATE: f32 = 12.5;
const RETURN_AMPLITUDE: f32 = 0.31;
const VELOCITY_WINDOW: f32 = 0.05;
const LINE_HEIGHT: f32 = 20.;

/// An edge returning to rest.
struct Release {
    from: f32,
    velocity: f32,
    start: Instant,
}

impl Release {
    fn sample(&self, now: Instant) -> (f32, bool) {
        let t = now.duration_since(self.start).as_secs_f32();
        let decay = (-RETURN_RATE * t).exp();
        let x = self.from * decay + soft_clamp(RETURN_AMPLITUDE * self.velocity * t * decay);
        let settled = t > 0.05 && x.abs() < 0.1;
        (if settled { 0. } else { x }, settled)
    }
}

#[derive(Clone, Copy, PartialEq)]
enum Phase {
    Idle,
    Touching,
    /// AppKit's momentum after the fingers lift. `spent` once it has struck
    /// an edge (or the gesture released a stretch): the rest is ignored.
    Momentum {
        spent: bool,
    },
}

pub struct ElasticScroll {
    /// Scroll position, always within `0..=max`.
    position: f32,
    /// Travel past an edge under the fingers, before the rubber band;
    /// negative past the top, positive past the bottom.
    force: f32,
    release: Option<Release>,
    phase: Phase,
    samples: VecDeque<(Instant, f32)>,
    viewport: f32,
    content: f32,
    /// Keep the end in view as the content grows, until the next scroll.
    following_end: bool,
}

impl Default for ElasticScroll {
    fn default() -> Self {
        Self {
            position: 0.,
            force: 0.,
            release: None,
            phase: Phase::Idle,
            samples: VecDeque::new(),
            viewport: 0.,
            content: 0.,
            following_end: false,
        }
    }
}

impl ElasticScroll {
    fn max(&self) -> f32 {
        (self.content - self.viewport).max(0.)
    }

    /// Feeds the measured sizes from the last layout.
    pub fn set_extent(&mut self, viewport: f32, content: f32) {
        self.viewport = viewport;
        self.content = content;
        self.position = if self.following_end {
            self.max()
        } else {
            self.position.clamp(0., self.max())
        };
    }

    pub fn follow_end(&mut self) {
        self.following_end = true;
    }

    /// The offset to draw at, stretch included, and whether an edge is still
    /// moving (the caller keeps requesting frames while it is).
    pub fn offset(&mut self, now: Instant) -> (f32, bool) {
        let over = match &self.release {
            Some(release) => {
                let (x, settled) = release.sample(now);
                if settled {
                    self.release = None;
                }
                x
            }
            None => self.stretch(self.force),
        };
        (self.position + over, self.release.is_some())
    }

    /// Scrolls by `dy` without any stretch (auto-scroll while dragging);
    /// returns whether it moved.
    pub fn scroll_by(&mut self, dy: f32) -> bool {
        if self.release.is_some() || self.force != 0. {
            return false;
        }
        self.following_end = false;
        let before = self.position;
        self.position = (self.position + dy).clamp(0., self.max());
        self.position != before
    }

    /// The scroll position, for keeping a list's place while it is away.
    pub fn position(&self) -> f32 {
        self.position
    }

    /// A list coming back, at rest at `position` (clamped to its extent).
    pub fn restore(&mut self, position: f32, content: f32) {
        self.reset();
        self.content = content;
        self.position = position.clamp(0., self.max());
    }

    /// Back to the top, at rest (a newly shown list).
    pub fn reset(&mut self) {
        *self = Self {
            viewport: self.viewport,
            content: self.content,
            ..Self::default()
        };
    }

    /// How far content runs past the top and the bottom of the viewport.
    pub fn hidden(&self, offset: f32) -> (f32, f32) {
        (offset.max(0.), (self.max() - offset).max(0.))
    }

    /// Applies one scroll event; returns whether anything moved.
    pub fn scroll(&mut self, event: &ScrollWheelEvent) -> bool {
        let now = Instant::now();
        self.following_end = false;
        let delta = event.delta.pixel_delta(px(LINE_HEIGHT));

        if !event.delta.precise() {
            self.release = None;
            self.force = 0.;
            self.position = (self.position - f32::from(delta.y)).clamp(0., self.max());
            return true;
        }
        let dy = -f32::from(delta.y);
        self.samples.push_back((now, dy));
        while self
            .samples
            .front()
            .is_some_and(|(t, _)| now.duration_since(*t).as_secs_f32() > VELOCITY_WINDOW)
        {
            self.samples.pop_front();
        }

        match (event.touch_phase, self.phase) {
            (TouchPhase::Started, _) => {
                // Fingers down: momentum stops, and an edge in motion is
                // caught where it is.
                self.phase = Phase::Touching;
                self.samples.clear();
                if let Some(release) = self.release.take() {
                    self.force = self.unstretch(release.sample(now).0);
                }
                self.drag(dy);
            }
            (TouchPhase::Ended | TouchPhase::Cancelled, _) => {
                self.drag(dy);
                let held = self.force != 0.;
                self.let_go(now);
                self.phase = Phase::Momentum { spent: held };
            }
            // GPUI reports a touch lifted without moving as a `Moved` of
            // nothing: let go of a held edge.
            (TouchPhase::Moved, Phase::Touching) if dy == 0. => {
                self.let_go(now);
                self.phase = Phase::Idle;
            }
            (TouchPhase::Moved, Phase::Touching) => self.drag(dy),
            (TouchPhase::Moved, Phase::Momentum { spent: true }) => return false,
            (TouchPhase::Moved, _) => {
                if dy == 0. {
                    return false;
                }
                let target = self.position + dy;
                self.position = target.clamp(0., self.max());
                if target != self.position {
                    // Struck an edge: throw it once with the fling's speed.
                    self.release = Some(Release {
                        from: 0.,
                        velocity: self.velocity(now),
                        start: now,
                    });
                    self.phase = Phase::Momentum { spent: true };
                }
            }
        }
        true
    }

    /// Scrolling speed over the last 50 ms, in px/s.
    fn velocity(&self, now: Instant) -> f32 {
        let Some((first, _)) = self.samples.front() else {
            return 0.;
        };
        let span = now.duration_since(*first).as_secs_f32().max(1. / 120.);
        self.samples.iter().map(|(_, dy)| dy).sum::<f32>() / span
    }

    /// Moves under the fingers: scrolls within range, stretches past it.
    fn drag(&mut self, dy: f32) {
        if dy == 0. {
            return;
        }
        let max = self.max();
        // Pushing back from a stretch unwinds it before scrolling again.
        if self.force != 0. && self.force.signum() != dy.signum() {
            let unwound = self.force + dy;
            if unwound.signum() == self.force.signum() {
                self.force = unwound;
            } else {
                self.force = 0.;
                self.position = (self.position + unwound).clamp(0., max);
            }
            return;
        }
        let target = self.position + dy;
        self.position = target.clamp(0., max);
        self.force += target - self.position;
    }

    fn let_go(&mut self, now: Instant) {
        if self.force != 0. {
            self.release = Some(Release {
                from: self.stretch(self.force),
                velocity: 0.,
                start: now,
            });
            self.force = 0.;
        }
    }

    /// AppKit's hyperbolic rubber band, eased into the maximum stretch.
    fn stretch(&self, force: f32) -> f32 {
        let d = self.viewport.max(1.);
        let x = force.abs();
        let hyperbolic = (1. - 1. / (x * HYPERBOLIC_COEFFICIENT / d + 1.)) * d;
        force.signum() * soft_clamp(hyperbolic)
    }

    fn unstretch(&self, stretch: f32) -> f32 {
        let d = self.viewport.max(1.);
        let hyperbolic = soft_unclamp(stretch.abs()).min(d * 0.999);
        stretch.signum() * d / HYPERBOLIC_COEFFICIENT * (1. / (1. - hyperbolic / d) - 1.)
    }
}

/// Eases a displacement into `MAX_STRETCH`: exact up to half of it, then
/// approaching it with a continuous slope.
fn soft_clamp(x: f32) -> f32 {
    const KNEE: f32 = MAX_STRETCH / 2.;
    let a = x.abs();
    if a <= KNEE {
        return x;
    }
    let room = MAX_STRETCH - KNEE;
    x.signum() * (KNEE + room * (1. - (-(a - KNEE) / room).exp()))
}

fn soft_unclamp(y: f32) -> f32 {
    const KNEE: f32 = MAX_STRETCH / 2.;
    let a = y.abs();
    if a <= KNEE {
        return y;
    }
    let room = MAX_STRETCH - KNEE;
    let f = ((a - KNEE) / room).min(0.999);
    y.signum() * (KNEE - room * (1. - f).ln())
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use gpui::{Modifiers, ScrollDelta, point};

    use super::*;

    fn event(dy: f32, touch_phase: TouchPhase) -> ScrollWheelEvent {
        ScrollWheelEvent {
            position: point(px(0.), px(0.)),
            // GPUI's deltas move content: scrolling down is negative.
            delta: ScrollDelta::Pixels(point(px(0.), px(-dy))),
            modifiers: Modifiers::default(),
            touch_phase,
        }
    }

    fn scroller() -> ElasticScroll {
        let mut s = ElasticScroll::default();
        s.set_extent(300., 1000.);
        s
    }

    #[test]
    fn stretch_matches_appkit() {
        // 7 px for 100 px of travel past the end of a 300 px viewport.
        assert!((scroller().stretch(100.) - 7.).abs() < 0.5);
        // Never past Finder's 36 px.
        assert!(scroller().stretch(100_000.) <= MAX_STRETCH);
    }

    #[test]
    fn unstretch_inverts_stretch() {
        let s = scroller();
        for force in [10., 100., 600.] {
            assert!((s.unstretch(s.stretch(force)) - force).abs() < 0.5);
        }
    }

    #[test]
    fn released_edge_halves_in_55ms_without_overshoot() {
        let start = Instant::now();
        let release = Release {
            from: 20.,
            velocity: 0.,
            start,
        };
        let (half, _) = release.sample(start + Duration::from_millis(55));
        assert!((half - 10.).abs() < 0.3, "{half}");
        for ms in (0..800).step_by(5) {
            assert!(release.sample(start + Duration::from_millis(ms)).0 >= 0.);
        }
    }

    #[test]
    fn fling_peaks_like_appkit() {
        let start = Instant::now();
        let release = Release {
            from: 0.,
            velocity: 1500.,
            start,
        };
        let (peak_ms, peak) = (0..300)
            .map(|ms| (ms, release.sample(start + Duration::from_millis(ms)).0))
            .fold((0, 0f32), |a, b| if b.1 > a.1 { b } else { a });
        assert!((peak - 14.).abs() < 1.5, "{peak}");
        assert!((70..=90).contains(&peak_ms), "{peak_ms}");
    }

    #[test]
    fn momentum_strikes_the_edge_once() {
        let mut s = scroller();
        s.position = 50.;
        s.scroll(&event(0., TouchPhase::Started));
        s.scroll(&event(-30., TouchPhase::Moved));
        s.scroll(&event(0., TouchPhase::Ended));
        assert!(s.scroll(&event(-40., TouchPhase::Moved)));
        assert!(s.release.is_some());
        // The bounce settles; AppKit keeps sending the gesture's momentum.
        s.release = None;
        for _ in 0..30 {
            assert!(!s.scroll(&event(-5., TouchPhase::Moved)));
        }
        assert!(s.release.is_none());
        assert_eq!(s.position, 0.);
    }

    #[test]
    fn dragging_past_the_edge_resists() {
        let mut s = scroller();
        s.scroll(&event(0., TouchPhase::Started));
        for _ in 0..10 {
            s.scroll(&event(-10., TouchPhase::Moved));
        }
        let (offset, _) = s.offset(Instant::now());
        assert!(offset < 0. && offset > -8., "{offset}");
    }
}
