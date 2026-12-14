//! Stand-in for a Chromium-owned X11 application: this process owns the
//! top-level windows and the event loop, GPUI draws into a child window of
//! each and runs only when the loop dispatches it (`cargo run -- --hosted`).
use std::{cell::RefCell, os::fd::AsRawFd, rc::Rc};

use gpui::{Application, QuitMode};
use x11rb::{
    connection::Connection,
    protocol::{
        Event,
        xproto::{
            AtomEnum, ClientMessageEvent, ConfigureWindowAux, ConnectionExt as _,
            CreateWindowAux, EventMask, PropMode, WindowClass,
        },
    },
    rust_connection::RustConnection,
    wrapper::ConnectionExt as _,
};

use crate::Assets;

struct Host {
    conn: RustConnection,
    root: u32,
    wm_protocols: u32,
    wm_delete_window: u32,
    /// The top-level windows made for GPUI.
    windows: RefCell<Vec<u32>>,
}

impl Host {
    fn create_window(&self, params: &gpui::WindowParams) -> anyhow::Result<u32> {
        let conn = &self.conn;
        let window = conn.generate_id()?;
        let size = params.bounds.size;
        conn.create_window(
            x11rb::COPY_DEPTH_FROM_PARENT,
            window,
            self.root,
            0,
            0,
            f32::from(size.width) as u16,
            f32::from(size.height) as u16,
            0,
            WindowClass::INPUT_OUTPUT,
            x11rb::COPY_FROM_PARENT,
            &CreateWindowAux::new()
                .background_pixel(0x161616)
                .event_mask(EventMask::STRUCTURE_NOTIFY),
        )?;
        conn.change_property8(
            PropMode::REPLACE,
            window,
            AtomEnum::WM_NAME,
            AtomEnum::STRING,
            b"Blue (hosted)",
        )?;
        conn.change_property32(
            PropMode::REPLACE,
            window,
            self.wm_protocols,
            AtomEnum::ATOM,
            &[self.wm_delete_window],
        )?;
        conn.map_window(window)?;
        conn.flush()?;
        self.windows.borrow_mut().push(window);
        Ok(window)
    }

    /// GPUI's child fills its top-level window.
    fn fit_children(&self, window: u32, width: u16, height: u16) -> anyhow::Result<()> {
        for child in self.conn.query_tree(window)?.reply()?.children {
            self.conn.configure_window(
                child,
                &ConfigureWindowAux::new()
                    .x(0)
                    .y(0)
                    .width(u32::from(width))
                    .height(u32::from(height)),
            )?;
        }
        self.conn.flush()?;
        Ok(())
    }

    /// Handles this process's own X events; false once the last window is
    /// closed.
    fn handle_events(&self) -> anyhow::Result<bool> {
        while let Some(event) = self.conn.poll_for_event()? {
            match event {
                Event::ConfigureNotify(event) if self.windows.borrow().contains(&event.window) => {
                    self.fit_children(event.window, event.width, event.height)?;
                }
                Event::ClientMessage(ClientMessageEvent { window, data, .. })
                    if data.as_data32()[0] == self.wm_delete_window =>
                {
                    self.conn.destroy_window(window)?;
                    self.conn.flush()?;
                    self.windows.borrow_mut().retain(|w| *w != window);
                }
                _ => {}
            }
        }
        Ok(!self.windows.borrow().is_empty())
    }
}

pub fn run() {
    let (conn, screen) = x11rb::connect(None).expect("an X11 display");
    let root = conn.setup().roots[screen].root;
    let atom = |name: &[u8]| conn.intern_atom(false, name).unwrap().reply().unwrap().atom;
    let host = Rc::new(Host {
        wm_protocols: atom(b"WM_PROTOCOLS"),
        wm_delete_window: atom(b"WM_DELETE_WINDOW"),
        conn,
        root,
        windows: RefCell::default(),
    });

    let (platform, gpui_loop) = gpui_platform::hosted_x11({
        let host = host.clone();
        move |params| host.create_window(params)
    })
    .expect("a hosted GPUI");
    let _app = Application::with_platform(platform)
        .with_assets(Assets)
        .with_quit_mode(QuitMode::Explicit)
        .run(|cx| {
            crate::open_browser(cx);
            crate::script::run(cx);
        });

    // The host's loop: wait on its own connection and on GPUI's, run
    // whichever is ready.
    let host_fd = host.conn.stream().as_raw_fd();
    loop {
        let mut fds = [
            libc::pollfd { fd: host_fd, events: libc::POLLIN, revents: 0 },
            libc::pollfd { fd: gpui_loop.fd(), events: libc::POLLIN, revents: 0 },
        ];
        unsafe { libc::poll(fds.as_mut_ptr(), fds.len() as libc::nfds_t, -1) };
        if !host.handle_events().expect("the host's X connection") {
            return;
        }
        gpui_loop.dispatch();
    }
}
