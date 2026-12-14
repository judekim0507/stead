//! The window's own frame where the platform draws none (Linux, Windows).
//! The title row keeps the platform's own window buttons, in the place macOS
//! puts its traffic lights, and on Linux the edges resize the window.

use gpui::{
    AnyElement, App, Decorations, InteractiveElement, MouseButton, MouseDownEvent, Pixels, Point,
    ResizeEdge, SharedString, Window, WindowButton, div, hsla, prelude::*, px,
};

/// How far in from the window's edge a press resizes it.
const EDGE: f32 = 5.;
const CORNER: f32 = 14.;

/// Whether GPUI draws the frame: on Windows always (the title bar is
/// hidden), on Linux when the compositor took client-side decorations.
pub fn drawn(window: &Window) -> bool {
    cfg!(target_os = "windows") || matches!(window.window_decorations(), Decorations::Client { .. })
}

/// Makes `element` part of the title bar: dragging it moves the window,
/// double-clicking zooms it and, on Linux, right-clicking opens the
/// window manager's menu.
pub fn title_bar<E: InteractiveElement>(element: E) -> E {
    element
        .on_mouse_down(MouseButton::Left, |event: &MouseDownEvent, window, _| {
            if event.click_count == 2 {
                #[cfg(target_os = "macos")]
                window.titlebar_double_click();
                #[cfg(not(target_os = "macos"))]
                window.zoom_window();
            } else {
                window.start_window_move();
            }
        })
        .on_mouse_down(MouseButton::Right, |event: &MouseDownEvent, window, cx| {
            if cfg!(any(target_os = "linux", target_os = "freebsd")) {
                cx.stop_propagation();
                window.show_window_menu(event.position);
            }
        })
}

/// The desktop's window buttons, in its order: GNOME's `button-layout`
/// (or GTK's decoration layout) on Linux, minimize, maximize and close
/// elsewhere.
fn buttons(cx: &App) -> Vec<WindowButton> {
    let default = vec![WindowButton::Minimize, WindowButton::Maximize, WindowButton::Close];
    let Some(layout) = cx.button_layout() else {
        return default;
    };
    let buttons: Vec<_> = layout.left.iter().chain(&layout.right).flatten().copied().collect();
    if buttons.is_empty() { default } else { buttons }
}

/// The window's buttons, their row's top left at `origin`.
pub fn controls(origin: Point<Pixels>, window: &Window, cx: &App) -> impl IntoElement {
    let maximized = window.is_maximized();
    div()
        .id("window-controls")
        .absolute()
        .left(origin.x)
        .top(origin.y)
        .flex()
        .items_center()
        .gap(px(platform::GAP))
        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .children(buttons(cx).into_iter().map(|button| platform::button(button, maximized)))
}

/// The toolbar's width the buttons take, with the space after them.
pub const RESERVED: f32 = platform::LEFT + 3. * platform::SIZE.0 + 2. * platform::GAP + 8.;

/// Where the row of buttons starts within the sidebar's toolbar.
pub fn origin(toolbar_height: f32) -> Point<Pixels> {
    gpui::point(px(platform::LEFT), px((toolbar_height - platform::SIZE.1) / 2.))
}

fn id(button: WindowButton) -> &'static str {
    match button {
        WindowButton::Minimize => "window-minimize",
        WindowButton::Maximize => "window-maximize",
        WindowButton::Close => "window-close",
    }
}

/// GTK's window buttons, as libadwaita draws them: a round 24 px button
/// with the icon theme's symbolic glyph.
#[cfg(not(target_os = "windows"))]
mod platform {
    use super::*;
    use std::{
        path::{Path, PathBuf},
        sync::OnceLock,
    };

    pub const LEFT: f32 = 8.;
    pub const GAP: f32 = 6.;
    pub const SIZE: (f32, f32) = (24., 24.);

    pub fn button(button: WindowButton, maximized: bool) -> AnyElement {
        let name = match button {
            WindowButton::Minimize => "window-minimize-symbolic",
            WindowButton::Maximize if maximized => "window-restore-symbolic",
            WindowButton::Maximize => "window-maximize-symbolic",
            WindowButton::Close => "window-close-symbolic",
        };
        let glyph = match symbolic_icon(name) {
            Some(path) => gpui::svg()
                .external_path(path)
                .size(px(16.))
                .text_color(hsla(0., 0., 1., 0.9))
                .into_any_element(),
            None => div().into_any_element(),
        };
        div()
            .id(id(button))
            .size(px(SIZE.0))
            .flex()
            .items_center()
            .justify_center()
            .rounded_full()
            .bg(hsla(0., 0., 1., 0.1))
            .hover_style(|s| s.bg(hsla(0., 0., 1., 0.15)))
            .active_style(|s| s.bg(hsla(0., 0., 1., 0.3)))
            .child(glyph)
            .on_click(move |_, window, _| match button {
                WindowButton::Minimize => window.minimize_window(),
                WindowButton::Maximize => window.zoom_window(),
                WindowButton::Close => window.remove_window(),
            })
            .into_any_element()
    }

    /// The SVG for a symbolic icon: from the GTK icon theme, then Adwaita,
    /// GTK's own fallback.
    fn symbolic_icon(name: &str) -> Option<SharedString> {
        static ICONS: OnceLock<Vec<(&'static str, Option<SharedString>)>> = OnceLock::new();
        let icons = ICONS.get_or_init(|| {
            let themes: Vec<String> = gtk_icon_theme().into_iter().chain(["Adwaita".into()]).collect();
            let dirs = icon_dirs();
            [
                "window-minimize-symbolic",
                "window-maximize-symbolic",
                "window-restore-symbolic",
                "window-close-symbolic",
            ]
            .map(|icon| {
                let file = format!("{icon}.svg");
                let found = themes.iter().find_map(|theme| {
                    dirs.iter().find_map(|dir| find(&dir.join(theme), &file))
                });
                (icon, found.map(|path| path.to_string_lossy().into_owned().into()))
            })
            .into()
        });
        icons.iter().find(|(icon, _)| *icon == name).and_then(|(_, path)| path.clone())
    }

    fn gtk_icon_theme() -> Option<String> {
        let config = std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .or_else(|| std::env::var_os("HOME").map(|home| Path::new(&home).join(".config")))?;
        ["gtk-4.0", "gtk-3.0"].iter().find_map(|gtk| {
            let settings = std::fs::read_to_string(config.join(gtk).join("settings.ini")).ok()?;
            settings.lines().find_map(|line| {
                let (key, value) = line.split_once('=')?;
                (key.trim() == "gtk-icon-theme-name").then(|| value.trim().trim_matches('"').to_string())
            })
        })
    }

    fn icon_dirs() -> Vec<PathBuf> {
        let home = std::env::var_os("HOME").map(PathBuf::from);
        let data_home = std::env::var_os("XDG_DATA_HOME")
            .map(PathBuf::from)
            .or_else(|| home.as_ref().map(|home| home.join(".local/share")));
        let data_dirs = std::env::var("XDG_DATA_DIRS")
            .ok()
            .filter(|dirs| !dirs.is_empty())
            .unwrap_or_else(|| "/usr/local/share:/usr/share".into());
        home.map(|home| home.join(".icons"))
            .into_iter()
            .chain(data_home.map(|dir| dir.join("icons")))
            .chain(data_dirs.split(':').map(|dir| Path::new(dir).join("icons")))
            .collect()
    }

    fn find(dir: &Path, file: &str) -> Option<PathBuf> {
        let entries = std::fs::read_dir(dir).ok()?;
        let mut subdirs = Vec::new();
        for entry in entries.flatten() {
            let path = entry.path();
            if path.is_dir() {
                subdirs.push(path);
            } else if entry.file_name() == file {
                return Some(path);
            }
        }
        subdirs.sort();
        subdirs.iter().find_map(|subdir| find(subdir, file))
    }
}

/// Windows' caption buttons: Segoe Fluent Icons glyphs, the close button
/// turning red, each hit-tested as the system's own (Snap Layouts included).
#[cfg(target_os = "windows")]
mod platform {
    use super::*;
    use gpui::{WindowControlArea, rgb};

    pub const LEFT: f32 = 0.;
    pub const GAP: f32 = 0.;
    pub const SIZE: (f32, f32) = (46., 32.);

    pub fn button(button: WindowButton, maximized: bool) -> AnyElement {
        let (glyph, area) = match button {
            WindowButton::Minimize => ("\u{e921}", WindowControlArea::Min),
            WindowButton::Maximize if maximized => ("\u{e923}", WindowControlArea::Max),
            WindowButton::Maximize => ("\u{e922}", WindowControlArea::Max),
            WindowButton::Close => ("\u{e8bb}", WindowControlArea::Close),
        };
        let close = matches!(button, WindowButton::Close);
        div()
            .id(id(button))
            .w(px(SIZE.0))
            .h(px(SIZE.1))
            .flex()
            .items_center()
            .justify_center()
            .font_family(SharedString::from("Segoe Fluent Icons"))
            .text_size(px(10.))
            .text_color(hsla(0., 0., 1., 0.9))
            .hover_style(move |s| if close { s.bg(rgb(0xc42b1c)).text_color(gpui::white()) } else { s.bg(hsla(0., 0., 1., 0.06)) })
            .window_control_area(area)
            .child(glyph)
            .into_any_element()
    }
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
