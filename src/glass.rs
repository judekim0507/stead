//! The platform's native materials under GPUI: liquid glass and the window
//! ground on macOS (`macos.rs`). Elsewhere there are none yet, and callers
//! fall back to drawing in GPUI (`Glass::new` is `None`, the rest no-ops).

#[cfg(target_os = "macos")]
mod macos;
#[cfg(target_os = "macos")]
pub use macos::*;

#[cfg(not(target_os = "macos"))]
mod other {
    use gpui::{Bounds, Pixels, Window};

    /// Whether the window paints the ground under GPUI (GPUI paints it
    /// otherwise).
    pub const WINDOW_PAINTS_GROUND: bool = false;

    /// Whether the platform draws the window's frame and traffic lights.
    pub const NATIVE_FRAME: bool = false;

    pub fn paint_ground(_window: &Window, _rgb: [f64; 3]) {}

    /// The macOS traffic lights; there are none here.
    pub struct TrafficLights;

    impl TrafficLights {
        pub fn capture(_window: &Window) -> Option<Self> {
            None
        }

        pub fn offset(&self, _dx: f64) {}
    }

    pub enum Glass {}

    impl Glass {
        pub fn new(_window: &Window, _radius: f64) -> Option<Self> {
            None
        }

        pub fn hide(&self) {
            match *self {}
        }

        pub fn place(&self, _clip: Bounds<Pixels>, _shape: Bounds<Pixels>, _alpha: f32) {
            match *self {}
        }
    }
}
#[cfg(not(target_os = "macos"))]
pub use other::*;
