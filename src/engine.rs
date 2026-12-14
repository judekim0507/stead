//! The macOS browser process calls these entry points synchronously on its UI
//! thread. Chromium owns the tabs, the host view, and all task scheduling.
//! No Rust allocations or pointers to Chromium objects cross back to C++.
use std::{
    cell::{Cell, RefCell},
    collections::HashMap,
    ffi::{CStr, CString, c_char, c_void},
    panic::{AssertUnwindSafe, catch_unwind},
    rc::Rc,
    sync::Arc,
};

use gpui::{
    AppContext, Application, ApplicationHandle, MacosWindowBackground, QuitMode, WindowHandle,
    WindowOptions,
};
use gpui_platform::MacPlatform;
use objc2::{MainThreadMarker, rc::Retained};
use objc2_app_kit::{
    NSAppearance, NSAppearanceCustomization, NSAppearanceNameDarkAqua, NSColor, NSView,
};
use serde::Deserialize;

use crate::{Assets, browser::Browser};

#[derive(Deserialize)]
pub struct Snapshot {
    pub tabs: Vec<Tab>,
    pub active: u64,
    #[serde(default)]
    pub selected: Vec<u64>,
    pub can_go_back: bool,
    pub can_go_forward: bool,
    #[serde(default)]
    pub insecure: bool,
    /// The extensions menu is open from the address row's button.
    #[serde(default)]
    pub extensions_menu: bool,
    /// The window browses privately.
    #[serde(default)]
    pub private: bool,
    /// The active tab is a search engine's results.
    #[serde(default)]
    pub query: Option<Query>,
    /// Present while the address field is being edited.
    #[serde(default)]
    pub omnibox: Option<Omnibox>,
    /// The window's spaces, in order, and the one it shows.
    #[serde(default)]
    pub spaces: Vec<SpaceInfo>,
    #[serde(default)]
    pub space: String,
}

#[derive(Deserialize, Clone)]
pub struct SpaceInfo {
    pub id: String,
    pub name: String,
    /// One of the colors Chromium names; empty for gray.
    #[serde(default)]
    pub color: String,
}

#[derive(Deserialize)]
pub struct Query {
    pub engine: String,
    pub terms: String,
}

#[derive(Deserialize)]
pub struct Omnibox {
    /// The highlighted suggestion; negative for none.
    pub selected: i64,
    /// What is typed, drawn by the shell while the bar fades out.
    #[serde(default)]
    pub text: String,
    /// The bar opens a new tab (Arc's new tab) rather than this page.
    #[serde(default)]
    pub new_tab: bool,
    /// How far the surface reaches left of the window (a hidden sidebar).
    #[serde(default)]
    pub inset: f32,
    pub suggestions: Vec<Suggestion>,
    /// The site being searched, and the one Tab would search.
    #[serde(default)]
    pub site: Option<Site>,
    #[serde(default)]
    pub tab_hint: Option<Site>,
}

/// A site the command bar searches: its name, favicon and colour.
#[derive(Deserialize, Clone)]
pub struct Site {
    pub name: String,
    #[serde(default)]
    pub icon: u64,
    #[serde(skip)]
    pub favicon: Option<Arc<gpui::RenderImage>>,
    #[serde(skip)]
    pub accent: Option<[f32; 3]>,
}

#[derive(Deserialize, Clone)]
pub struct Suggestion {
    /// "search", "history", "url" or "tab".
    pub kind: String,
    pub title: String,
    #[serde(default)]
    pub detail: String,
    #[serde(default)]
    pub hint: String,
    #[serde(default)]
    pub icon: u64,
    #[serde(skip)]
    pub favicon: Option<Arc<gpui::RenderImage>>,
}

/// Suggestions' favicon ids start here, apart from tab ids.
const SUGGESTION_ICONS: u64 = 1 << 40;

#[derive(Deserialize)]
pub struct Tab {
    pub id: u64,
    pub title: String,
    pub url: String,
    pub pinned: bool,
    pub loading: bool,
    /// Playing sound now or a moment ago, and muted.
    #[serde(default)]
    pub audible: bool,
    #[serde(default)]
    pub muted: bool,
    /// Its space's id; empty without spaces.
    #[serde(default)]
    pub space: String,
    /// Its split view's id, shared by both its tabs; 0 outside one.
    #[serde(default)]
    pub split: u64,
    #[serde(skip)]
    pub favicon: Option<Arc<gpui::RenderImage>>,
}

type SendCommand = unsafe extern "C" fn(*mut c_void, *const c_char, u64, *const c_char);

struct Connection {
    context: *mut c_void,
    send: SendCommand,
    attached: Cell<bool>,
}

#[derive(Clone)]
pub struct Session(Rc<Connection>);

impl Session {
    pub fn command(&self, action: &str, tab: u64, value: &str) {
        if !self.0.attached.get() {
            return;
        }
        let (Ok(action), Ok(value)) = (CString::new(action), CString::new(value)) else {
            return;
        };
        // SAFETY: unmount invalidates all session clones before the host
        // releases its context. The host copies strings and posts a task.
        unsafe { (self.0.send)(self.0.context, action.as_ptr(), tab, value.as_ptr()) };
    }
}

struct Mount {
    window: WindowHandle<Browser>,
    flush_frame: Option<Rc<dyn Fn()>>,
    session: Session,
    icons: HashMap<u64, Arc<gpui::RenderImage>>,
    pending: HashMap<u64, Option<Arc<gpui::RenderImage>>>,
    /// Suggestions' favicons, kept for the session: Chromium sends each once.
    suggestion_icons: HashMap<u64, Arc<gpui::RenderImage>>,
    /// Their colours, read as they arrive.
    accents: HashMap<u64, [f32; 3]>,
}

struct Shell {
    app: ApplicationHandle,
    parent: Rc<Cell<Option<Retained<NSView>>>>,
    windows: HashMap<u64, Mount>,
    next_id: u64,
}

impl Shell {
    fn new() -> Self {
        let parent = Rc::new(Cell::new(None));
        let pending = parent.clone();
        let platform = MacPlatform::hosted_view(move |_| {
            pending
                .take()
                .ok_or_else(|| std::io::Error::other("missing Stead mount point").into())
        });
        let app = Application::with_platform(Rc::new(platform))
            .with_assets(Assets)
            .with_quit_mode(QuitMode::Explicit)
            .run(|_| {});
        Self {
            app,
            parent,
            windows: HashMap::new(),
            next_id: 1,
        }
    }

    fn mount(&mut self, view: Retained<NSView>, session: Session) -> u64 {
        if view.window().is_none() || view.subviews().count() != 0 {
            return 0;
        }
        view.setWantsLayer(true);
        if let Some(layer) = view.layer() {
            let g = 22.0 / 255.0;
            let color = NSColor::colorWithSRGBRed_green_blue_alpha(g, g, g, 1.0);
            layer.setBackgroundColor(Some(&color.CGColor()));
        }
        view.setAppearance(
            NSAppearance::appearanceNamed(unsafe { NSAppearanceNameDarkAqua }).as_deref(),
        );
        self.parent.set(Some(view));
        let options = WindowOptions {
            macos_window_background: MacosWindowBackground::Transparent,
            focus: false,
            show: false,
            ..Default::default()
        };
        let flush_frame = Rc::new(Cell::new(None));
        let capture_flusher = flush_frame.clone();
        let result = self.app.update(|cx| {
            cx.open_window(options, |window, cx| {
                capture_flusher.set(window.frame_flusher());
                cx.new(|cx| {
                    let mut browser = Browser::empty(cx);
                    browser.connect(session.clone(), cx);
                    browser
                })
            })
        });
        self.parent.take();
        let window = match result {
            Ok(window) => window,
            Err(err) => {
                session.0.attached.set(false);
                eprintln!("Stead couldn't mount the sidebar ({err})");
                return 0;
            }
        };
        let id = self.next_id;
        self.next_id += 1;
        self.windows.insert(
            id,
            Mount {
                window,
                flush_frame: flush_frame.take(),
                session,
                icons: HashMap::new(),
                pending: HashMap::new(),
                suggestion_icons: HashMap::new(),
                accents: HashMap::new(),
            },
        );
        // Test hook: BLUE_SCRIPT drives the first window, as in the prototype.
        if self.windows.len() == 1 && std::env::var_os("BLUE_SCRIPT").is_some() {
            self.app.update(crate::script::run);
        }
        id
    }
}

thread_local! {
    static SHELL: RefCell<Option<Shell>> = const { RefCell::new(None) };
}

fn on_ui_thread<T: Default>(f: impl FnOnce(&mut Option<Shell>) -> T) -> T {
    if MainThreadMarker::new().is_none() {
        return T::default();
    }
    catch_unwind(AssertUnwindSafe(|| {
        SHELL
            .try_with(|shell| f(&mut shell.borrow_mut()))
            .unwrap_or_default()
    }))
    .unwrap_or_default()
}

/// Pre-initializes shared Metal pipelines and system UI fonts.
/// Safe to call from any thread ahead of `stead_mount_v1`.
#[unsafe(no_mangle)]
pub extern "C" fn stead_prewarm_v1() {
    let _ = catch_unwind(AssertUnwindSafe(|| {
        MacPlatform::prewarm();
    }));
}

/// # Safety
/// Pass an attached, dedicated NSView and a callback/context pair that
/// stays valid until unmount. All calls must be serialized on the UI thread.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn stead_mount_v1(
    parent: *mut NSView,
    context: *mut c_void,
    send: Option<SendCommand>,
) -> u64 {
    on_ui_thread(|shell| {
        let (Some(view), Some(send)) = (unsafe { Retained::retain(parent) }, send) else {
            return 0;
        };
        let session = Session(Rc::new(Connection {
            context,
            send,
            attached: Cell::new(true),
        }));
        shell.get_or_insert_with(Shell::new).mount(view, session)
    })
}

/// Stage only changed favicons. The immediately following snapshot commits
/// them, so a page title and icon replacement are presented together.
///
/// # Safety
/// A non-null pointer must reference a top-down, tightly packed 32x32
/// straight-alpha BGRA8 bitmap for this call. Null clears the old icon.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn stead_favicon_v1(id: u64, tab: u64, pixels: *const u8) {
    on_ui_thread(|shell| {
        let Some(mount) = shell.as_mut().and_then(|s| s.windows.get_mut(&id)) else {
            return;
        };
        let icon = if pixels.is_null() {
            None
        } else {
            let bgra = unsafe { std::slice::from_raw_parts(pixels, 32 * 32 * 4) };
            if tab >= SUGGESTION_ICONS {
                match crate::accent::accent(bgra) {
                    Some(accent) => mount.accents.insert(tab, accent),
                    None => mount.accents.remove(&tab),
                };
            }
            let frame = image::RgbaImage::from_raw(32, 32, bgra.to_vec()).unwrap();
            Some(Arc::new(gpui::RenderImage::new([image::Frame::new(frame)])))
        };
        mount.pending.insert(tab, icon);
    });
}

/// # Safety
/// json must point to a borrowed, NUL-terminated UTF-8 snapshot for this call.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn stead_sync_v1(id: u64, json: *const c_char) {
    if json.is_null() {
        return;
    }
    let flusher = on_ui_thread(|shell| {
        let Some(shell) = shell else { return None };
        let Some(mount) = shell.windows.get_mut(&id) else {
            return None;
        };
        let bytes = unsafe { CStr::from_ptr(json) }.to_bytes();
        let Ok(mut snapshot) = serde_json::from_slice::<Snapshot>(bytes) else {
            return None;
        };
        let updated = shell.app.update(|cx| {
            mount.window.update(cx, |browser, window, cx| {
                let staged: Vec<u64> = mount
                    .pending
                    .keys()
                    .copied()
                    .filter(|id| *id >= SUGGESTION_ICONS)
                    .collect();
                for id in staged {
                    match mount.pending.remove(&id).flatten() {
                        Some(icon) => {
                            mount.suggestion_icons.insert(id, icon);
                        }
                        None => {
                            mount.accents.remove(&id);
                            if let Some(icon) = mount.suggestion_icons.remove(&id) {
                                let _ = window.drop_image(icon);
                            }
                        }
                    }
                }
                if let Some(omnibox) = &mut snapshot.omnibox {
                    for row in &mut omnibox.suggestions {
                        row.favicon = mount.suggestion_icons.get(&row.icon).cloned();
                    }
                    for site in omnibox.site.iter_mut().chain(&mut omnibox.tab_hint) {
                        site.favicon = mount.suggestion_icons.get(&site.icon).cloned();
                        site.accent = site.favicon.as_ref().and(mount.accents.get(&site.icon).copied());
                    }
                }
                if !mount.pending.is_empty() || !mount.icons.is_empty() {
                    let mut old = std::mem::take(&mut mount.icons);
                    for tab in &mut snapshot.tabs {
                        tab.favicon = mount
                            .pending
                            .remove(&tab.id)
                            .unwrap_or_else(|| old.remove(&tab.id));
                        if let Some(icon) = &tab.favicon {
                            mount.icons.insert(tab.id, icon.clone());
                        }
                    }
                    mount.pending.clear();
                    for icon in old.into_values() {
                        let _ = window.drop_image(icon);
                    }
                }
                browser.sync_tabs(snapshot, cx);
            })
        });
        // AppKit can detach a parent before Chromium tears down its host.
        if updated.is_err() {
            mount.session.0.attached.set(false);
            shell.windows.remove(&id);
            None
        } else {
            mount.flush_frame.clone()
        }
    });
    if let Some(flush) = flusher {
        let _ = catch_unwind(AssertUnwindSafe(|| flush()));
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn stead_unmount_v1(id: u64) {
    on_ui_thread(|shell| {
        let Some(shell) = shell else { return };
        let Some(mount) = shell.windows.remove(&id) else {
            return;
        };
        mount.session.0.attached.set(false);
        shell.app.update(|cx| {
            let _ = mount.window.update(cx, |_, window, _| {
                for icon in mount.icons.into_values().chain(mount.suggestion_icons.into_values()) {
                    let _ = window.drop_image(icon);
                }
                window.remove_window();
            });
        });
    });
}
