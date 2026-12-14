#[cfg(any(feature = "wayland", feature = "x11"))]
mod character_palette;
mod dispatcher;
mod headless;
mod keyboard;
mod platform;
mod system_notifications;
#[cfg(feature = "wayland")]
mod wayland;
#[cfg(feature = "x11")]
mod x11;

#[cfg(any(feature = "wayland", feature = "x11"))]
mod xdg_desktop_portal;

pub use dispatcher::*;
pub(crate) use headless::*;
pub(crate) use keyboard::*;
pub(crate) use platform::*;
#[cfg(feature = "wayland")]
pub(crate) use wayland::*;
#[cfg(feature = "x11")]
pub(crate) use x11::*;

use std::rc::Rc;

/// An embedding app's handle on a hosted GPUI: watch `fd` and call
/// `dispatch` when it is readable (blue patch).
#[cfg(feature = "x11")]
pub struct HostedLoop(X11Client);

#[cfg(feature = "x11")]
impl HostedLoop {
    pub fn fd(&self) -> std::os::fd::RawFd {
        self.0.hosted_fd()
    }

    pub fn dispatch(&self) {
        self.0.dispatch_hosted()
    }
}

/// An X11 platform whose windows are children of the X windows `parent`
/// returns, driven by the embedding app's loop through [HostedLoop]
/// (blue patch). `Application::run` returns at once.
#[cfg(feature = "x11")]
pub fn hosted_x11(
    parent: impl Fn(&gpui::WindowParams) -> anyhow::Result<u32> + 'static,
) -> anyhow::Result<(Rc<dyn gpui::Platform>, HostedLoop)> {
    let client = X11Client::hosted(parent)?;
    let platform = Rc::new(LinuxPlatform {
        inner: client.clone(),
    });
    Ok((platform, HostedLoop(client)))
}

/// Returns the default platform implementation for the current OS.
pub fn current_platform(headless: bool) -> Rc<dyn gpui::Platform> {
    #[cfg(feature = "x11")]
    use anyhow::Context as _;

    if headless {
        return Rc::new(LinuxPlatform {
            inner: HeadlessClient::new(),
        });
    }

    match gpui::guess_compositor() {
        #[cfg(feature = "wayland")]
        "Wayland" => Rc::new(LinuxPlatform {
            inner: WaylandClient::new(),
        }),

        #[cfg(feature = "x11")]
        "X11" => Rc::new(LinuxPlatform {
            inner: X11Client::new()
                .context("Failed to initialize X11 client.")
                .unwrap(),
        }),

        "Headless" => Rc::new(LinuxPlatform {
            inner: HeadlessClient::new(),
        }),
        _ => unreachable!(
            r#"At least one of the "wayland" or "x11" features must be enabled on gpui_linux or gpui_platform."#
        ),
    }
}
