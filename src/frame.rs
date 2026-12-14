//! The window's own frame where the platform draws none (Linux, Windows):
//! traffic lights in the sidebar's top row, as macOS places them, and on
//! Linux the edges to resize the window from.

use gpui::{
    AnyElement, Decorations, MouseButton, MouseDownEvent, Pixels, Point, ResizeEdge, Rgba, Window,
    WindowControlArea, div, hsla, prelude::*, px, rgb, rgba, svg,
};

/// One light's diameter and the space between two, as AppKit draws them.
const LIGHT: f32 = 12.;
const LIGHT_GAP: f32 = 8.;
/// How far in from the window's edge a press resizes it.
const EDGE: f32 = 6.;
const CORNER: f32 = 14.;

/// Whether GPUI draws the frame: on Windows always (the title bar is
/// hidden), on Linux when the compositor took client-side decorations.
pub fn drawn(window: &Window) -> bool {
    cfg!(target_os = "windows") || matches!(window.window_decorations(), Decorations::Client { .. })
}

/// A double-click on the title row: macOS's preference, elsewhere zoom.
pub fn double_click(window: &Window) {
    #[cfg(target_os = "macos")]
    window.titlebar_double_click();
    #[cfg(not(target_os = "macos"))]
    window.zoom_window();
}

#[derive(Clone, Copy)]
enum Light {
    Close,
    Minimize,
    Zoom,
}

impl Light {
    fn color(self) -> Rgba {
        match self {
            Self::Close => rgb(0xff5f57),
            Self::Minimize => rgb(0xfebc2e),
            Self::Zoom => rgb(0x28c840),
        }
    }

    fn glyph(self) -> AnyElement {
        let ink = hsla(0., 0., 0., 0.55);
        match self {
            Self::Close => svg()
                .path("icons/x.svg")
                .size(px(9.))
                .text_color(ink)
                .into_any_element(),
            Self::Minimize => div()
                .w(px(7.))
                .h(px(1.5))
                .rounded_full()
                .bg(ink)
                .into_any_element(),
            Self::Zoom => svg()
                .path("icons/plus.svg")
                .size(px(9.))
                .text_color(ink)
                .into_any_element(),
        }
    }

    fn act(self, window: &mut Window) {
        match self {
            Self::Close => window.remove_window(),
            Self::Minimize => window.minimize_window(),
            Self::Zoom => window.zoom_window(),
        }
    }

    fn area(self) -> WindowControlArea {
        match self {
            Self::Close => WindowControlArea::Close,
            Self::Minimize => WindowControlArea::Min,
            Self::Zoom => WindowControlArea::Max,
        }
    }
}

/// Close, minimize and zoom, their row's top left at `origin`. Grey while
/// the window is inactive; hovering the row shows their glyphs.
pub fn lights(origin: Point<Pixels>, window: &Window) -> impl IntoElement {
    let active = window.is_window_active();
    div()
        .id("traffic-lights")
        .group("traffic-lights")
        .absolute()
        .left(origin.x)
        .top(origin.y)
        .h(px(14.))
        .flex()
        .items_center()
        .gap(px(LIGHT_GAP))
        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .children([Light::Close, Light::Minimize, Light::Zoom].map(|light| {
            let id = match light {
                Light::Close => "light-close",
                Light::Minimize => "light-minimize",
                Light::Zoom => "light-zoom",
            };
            let fill = if active { light.color() } else { rgba(0xffffff29) };
            let button = div()
                .id(id)
                .size(px(LIGHT))
                .flex()
                .items_center()
                .justify_center()
                .rounded_full()
                .bg(fill)
                .group_hover_style("traffic-lights", move |s| s.bg(light.color()))
                .child(
                    div()
                        .invisible()
                        .group_hover_style("traffic-lights", |s| s.visible())
                        .child(light.glyph()),
                );
            // Windows hit-tests these as its caption buttons; elsewhere
            // GPUI acts on the click.
            if cfg!(target_os = "windows") {
                button.window_control_area(light.area())
            } else {
                button.on_click(move |_, window, _| light.act(window))
            }
        }))
}

/// Linux's resize edges and corners, over everything, except along edges
/// the window is tiled or maximized against.
pub fn resize_edges(window: &Window) -> Option<impl IntoElement> {
    let Decorations::Client { tiling } = window.window_decorations() else {
        return None;
    };
    if cfg!(target_os = "windows") || window.is_maximized() || window.is_fullscreen() {
        return None;
    }
    let edge = |id: &'static str, resize: ResizeEdge| {
        div()
            .id(id)
            .absolute()
            .cursor(resize.into())
            .on_mouse_down(MouseButton::Left, move |_: &MouseDownEvent, window, cx| {
                cx.stop_propagation();
                window.start_window_resize(resize);
            })
    };
    let (top, bottom, left, right) = (!tiling.top, !tiling.bottom, !tiling.left, !tiling.right);
    Some(
        div()
            .absolute()
            .size_full()
            .when(top, |d| d.child(edge("edge-top", ResizeEdge::Top).top_0().left_0().right_0().h(px(EDGE))))
            .when(bottom, |d| {
                d.child(edge("edge-bottom", ResizeEdge::Bottom).bottom_0().left_0().right_0().h(px(EDGE)))
            })
            .when(left, |d| d.child(edge("edge-left", ResizeEdge::Left).left_0().top_0().bottom_0().w(px(EDGE))))
            .when(right, |d| {
                d.child(edge("edge-right", ResizeEdge::Right).right_0().top_0().bottom_0().w(px(EDGE)))
            })
            .when(top && left, |d| {
                d.child(edge("corner-tl", ResizeEdge::TopLeft).top_0().left_0().size(px(CORNER)))
            })
            .when(top && right, |d| {
                d.child(edge("corner-tr", ResizeEdge::TopRight).top_0().right_0().size(px(CORNER)))
            })
            .when(bottom && left, |d| {
                d.child(edge("corner-bl", ResizeEdge::BottomLeft).bottom_0().left_0().size(px(CORNER)))
            })
            .when(bottom && right, |d| {
                d.child(edge("corner-br", ResizeEdge::BottomRight).bottom_0().right_0().size(px(CORNER)))
            }),
    )
}
