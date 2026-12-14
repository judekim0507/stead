//! Liquid glass behind GPUI, as in powermove's native materials: AppKit
//! `NSGlassEffectView`s under GPUI's transparent view.
//!
//! The window itself paints the sidebar ground and GPUI leaves the sidebar
//! clear, so the glass sits on the same ground the tabs are drawn over and
//! GPUI's text stays crisp on top of it. Needs macOS 26; without
//! `NSGlassEffectView`, callers draw a plain highlight instead.

use gpui::{Bounds, Pixels, Window};
use objc2::{MainThreadMarker, MainThreadOnly, rc::Retained, runtime::AnyClass};
use objc2_app_kit::{
    NSAppearance, NSAppearanceCustomization, NSAppearanceNameDarkAqua, NSButton, NSColor,
    NSGlassEffectView, NSGlassEffectViewStyle, NSView, NSWindowButton, NSWindowOrderingMode,
};
use objc2_foundation::{NSPoint, NSRect, NSSize};
use raw_window_handle::{HasWindowHandle, RawWindowHandle};

/// Whether the window paints the ground under GPUI (GPUI paints it
/// otherwise).
pub const WINDOW_PAINTS_GROUND: bool = true;

/// Whether the platform draws the window's frame and traffic lights.
pub const NATIVE_FRAME: bool = true;

/// GPUI's view and the window's content view that holds it.
pub(crate) fn views(window: &Window) -> Option<(&NSView, Retained<NSView>)> {
    let RawWindowHandle::AppKit(handle) = HasWindowHandle::window_handle(window).ok()?.as_raw()
    else {
        return None;
    };
    let gpui_view: &NSView = unsafe { handle.ns_view.cast().as_ref() };
    let content = unsafe { gpui_view.superview() }?;
    Some((gpui_view, content))
}

/// Paints the window's ground (sRGB) in the dark appearance, under GPUI's
/// transparent view.
pub fn paint_ground(window: &Window, [r, g, b]: [f64; 3]) {
    let Some(ns_window) = views(window).and_then(|(view, _)| view.window()) else {
        return;
    };
    ns_window.setBackgroundColor(Some(&NSColor::colorWithSRGBRed_green_blue_alpha(
        r, g, b, 1.,
    )));
    ns_window.setOpaque(true);
    ns_window.setAppearance(
        NSAppearance::appearanceNamed(unsafe { NSAppearanceNameDarkAqua }).as_deref(),
    );
}

/// The traffic lights, moved sideways with the sidebar so they travel with
/// it (they belong to its top row), from where GPUI placed them.
pub struct TrafficLights {
    buttons: Vec<(Retained<NSButton>, NSPoint)>,
}

impl TrafficLights {
    /// Records the lights where they are now: call while the sidebar is
    /// docked and still.
    pub fn capture(window: &Window) -> Option<Self> {
        let ns_window = views(window)?.0.window()?;
        let buttons = [
            NSWindowButton::CloseButton,
            NSWindowButton::MiniaturizeButton,
            NSWindowButton::ZoomButton,
        ]
        .into_iter()
        .filter_map(|kind| ns_window.standardWindowButton(kind))
        .map(|button| {
            let origin = button.frame().origin;
            (button, origin)
        })
        .collect();
        Some(Self { buttons })
    }

    pub fn offset(&self, dx: f64) {
        for (button, origin) in &self.buttons {
            button.setFrameOrigin(NSPoint::new(origin.x + dx, origin.y));
        }
    }
}

/// One glass shape, clipped to a rectangle of the window.
pub struct Glass {
    content: Retained<NSView>,
    clip: Retained<NSView>,
    view: Retained<NSGlassEffectView>,
}

impl Glass {
    /// `None` before macOS 26 or without an AppKit window.
    pub fn new(window: &Window, radius: f64) -> Option<Self> {
        let mtm = MainThreadMarker::new()?;
        AnyClass::get(c"NSGlassEffectView")?;
        let (gpui_view, content) = views(window)?;
        let clip = NSView::initWithFrame(NSView::alloc(mtm), NSRect::ZERO);
        clip.setWantsLayer(true);
        if let Some(layer) = clip.layer() {
            layer.setMasksToBounds(true);
        }
        let view = NSGlassEffectView::initWithFrame(NSGlassEffectView::alloc(mtm), NSRect::ZERO);
        view.setStyle(NSGlassEffectViewStyle::Regular);
        view.setCornerRadius(radius);
        view.setHidden(true);
        clip.addSubview(&view);
        content.addSubview_positioned_relativeTo(
            &clip,
            NSWindowOrderingMode::Below,
            Some(gpui_view),
        );
        Some(Self {
            content,
            clip,
            view,
        })
    }

    pub fn hide(&self) {
        self.view.setHidden(true);
    }

    /// Shows the glass at `shape`, clipped to `clip` (both in GPUI window
    /// coordinates, top-down), at `alpha`. Untinted: even a faint AppKit tint
    /// floods the glass with colour; the brand glow is GPUI's, over it.
    pub fn place(&self, clip: Bounds<Pixels>, shape: Bounds<Pixels>, alpha: f32) {
        let height = self.content.bounds().size.height;
        let rect = |b: Bounds<Pixels>, top: f64| {
            NSRect::new(
                NSPoint::new(
                    f64::from(f32::from(b.origin.x)),
                    top - f64::from(f32::from(b.origin.y + b.size.height)),
                ),
                NSSize::new(
                    f64::from(f32::from(b.size.width)),
                    f64::from(f32::from(b.size.height)),
                ),
            )
        };
        let clip_rect = rect(clip, height);
        self.clip.setFrame(clip_rect);
        // In the clip view's own bottom-up coordinates.
        let mut frame = rect(
            shape,
            f64::from(f32::from(clip.origin.y + clip.size.height)),
        );
        frame.origin.x -= clip_rect.origin.x;
        self.view.setFrame(frame);
        self.view.setAlphaValue(f64::from(alpha.clamp(0., 1.)));
        self.view.setHidden(alpha <= 0.01);
    }
}

impl Drop for Glass {
    fn drop(&mut self) {
        // A host window can outlive the GPUI surface it contains.
        self.clip.removeFromSuperview();
    }
}
