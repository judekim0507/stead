mod accent;
mod browser;
mod elastic;
#[cfg(target_os = "macos")]
mod engine;
mod frame;
mod glass;
#[cfg(target_os = "macos")]
mod host;
#[cfg(target_os = "linux")]
mod host_linux;
mod motion;
mod script;

use std::{
    borrow::Cow,
    fs,
    path::{Path, PathBuf},
};

use gpui::{
    App, AssetSource, Bounds, QuitMode, SharedString, TitlebarOptions, WindowBounds, WindowOptions,
    prelude::*, px, size,
};

/// Serves `assets/` from the source tree (icons for `svg()`).
struct Assets;

impl Assets {
    fn root() -> PathBuf {
        static ROOT: std::sync::OnceLock<PathBuf> = std::sync::OnceLock::new();
        ROOT.get_or_init(|| {
            if let Ok(exe) = std::env::current_exe()
                && let Some(contents) = exe.parent().and_then(Path::parent)
            {
                let bundled = contents.join("Resources/Stead");
                if bundled.is_dir() {
                    return bundled;
                }
            }
            PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("assets")
        })
        .clone()
    }
}

impl AssetSource for Assets {
    fn load(&self, path: &str) -> gpui::Result<Option<Cow<'static, [u8]>>> {
        Ok(fs::read(Self::root().join(path)).ok().map(Cow::Owned))
    }

    /// Every file under `path`: GPUI registers assets from this list, and
    /// loads only what it lists.
    fn list(&self, path: &str) -> gpui::Result<Vec<SharedString>> {
        fn walk(root: &Path, dir: &Path, out: &mut Vec<SharedString>) {
            for entry in fs::read_dir(dir).into_iter().flatten().flatten() {
                let path = entry.path();
                if path.is_dir() {
                    walk(root, &path, out);
                } else if let Ok(relative) = path.strip_prefix(root) {
                    out.push(relative.to_string_lossy().into_owned().into());
                }
            }
        }
        let root = Self::root();
        let mut out = Vec::new();
        walk(&root, &root.join(path), &mut out);
        Ok(out)
    }
}

/// Run inside a stand-in host app (`--hosted`) rather than on its own.
fn hosted() -> bool {
    std::env::args_os().any(|arg| arg == "--hosted")
}

pub fn run() {
    #[cfg(target_os = "macos")]
    if hosted() {
        return host::run();
    }
    #[cfg(target_os = "linux")]
    if hosted() {
        return host_linux::run();
    }

    gpui_platform::application()
        .with_assets(Assets)
        .with_quit_mode(QuitMode::LastWindowClosed)
        .run(|cx: &mut App| {
            open_browser(cx);
            cx.activate(true);
            script::run(cx);
        });
}

fn open_browser(cx: &mut App) -> gpui::WindowHandle<browser::Browser> {
    let bounds = Bounds::centered(None, size(px(1280.), px(820.)), cx);
    #[allow(unused_mut)]
    let mut options = WindowOptions {
        window_bounds: Some(WindowBounds::Windowed(bounds)),
        titlebar: Some(TitlebarOptions {
            title: Some("Blue".into()),
            appears_transparent: true,
            traffic_light_position: Some(browser::traffic_lights()),
        }),
        app_owns_titlebar_drag: true,
        window_min_size: Some(size(px(720.), px(480.))),
        ..Default::default()
    };
    // GPUI leaves the sidebar clear: the window paints the ground,
    // with liquid glass between them. Elsewhere GPUI paints it.
    #[cfg(target_os = "macos")]
    {
        options.macos_window_background = gpui::MacosWindowBackground::Transparent;
    }
    // Elsewhere GPUI draws the whole window, its frame included, unless a
    // host owns the window.
    #[cfg(not(target_os = "macos"))]
    if !hosted() {
        options.window_decorations = Some(gpui::WindowDecorations::Client);
    }
    cx.open_window(options, |_, cx| cx.new(browser::Browser::new))
        .unwrap()
}
