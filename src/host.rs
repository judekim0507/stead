//! Stand-in for a Chromium-owned AppKit application. GPUI mounts its Metal
//! view into our existing window, without running NSApp or taking its delegate.
use std::{cell::OnceCell, rc::Rc};

use gpui::{Application, ApplicationHandle, QuitMode};
use gpui_platform::MacPlatform;
use objc2::{
    DefinedClass, MainThreadMarker, MainThreadOnly, define_class, msg_send,
    rc::{Retained, Weak, autoreleasepool},
    runtime::ProtocolObject,
};
use objc2_app_kit::{
    NSApplication, NSApplicationActivationPolicy, NSApplicationDelegate, NSBackingStoreType,
    NSView, NSWindow, NSWindowDelegate, NSWindowStyleMask, NSWindowTabbingMode,
    NSWindowTitleVisibility,
};
use objc2_foundation::{
    NSNotification, NSObject, NSObjectProtocol, NSPoint, NSRect, NSSize, NSString,
};

define_class!(
    // SAFETY: The delegate and all GPUI entry points are main-thread only.
    #[unsafe(super(NSObject))]
    #[thread_kind = MainThreadOnly]
    #[name = "BlueHost"]
    #[ivars = OnceCell<ApplicationHandle>]
    struct Host;

    unsafe impl NSObjectProtocol for Host {}
    unsafe impl NSWindowDelegate for Host {}

    unsafe impl NSApplicationDelegate for Host {
        #[unsafe(method(applicationDidFinishLaunching:))]
        fn did_finish_launching(&self, _: &NSNotification) {
            let mtm = self.mtm();
            let host = Weak::new(self);
            let platform = MacPlatform::hosted(move |params| {
                let window = create_window(mtm, params);
                let delegate = host.load().expect("host outlives GPUI");
                window.setDelegate(Some(ProtocolObject::from_ref(&*delegate)));
                Ok(window)
            });
            let app = Application::with_platform(Rc::new(platform))
                .with_assets(crate::Assets)
                .with_quit_mode(QuitMode::Explicit)
                .run(|_| {});
            self.ivars().set(app).ok().expect("host launched twice");
            let app = self.ivars().get().unwrap();
            let view = app.update(mount);
            show(&view);
            app.update(|cx| {
                cx.activate(true);
                if checking() {
                    smoke_test(cx, view);
                } else {
                    crate::script::run(cx);
                }
            });
        }

        #[unsafe(method(applicationShouldTerminateAfterLastWindowClosed:))]
        fn terminate_after_last_window(&self, _: &NSApplication) -> bool {
            !checking()
        }
    }
);

fn create_window(mtm: MainThreadMarker, params: &gpui::WindowParams) -> Retained<NSWindow> {
    let size = NSSize::new(
        params.bounds.size.width.to_f64(),
        params.bounds.size.height.to_f64(),
    );
    let style = NSWindowStyleMask::Titled
        | NSWindowStyleMask::Closable
        | NSWindowStyleMask::Miniaturizable
        | NSWindowStyleMask::Resizable
        | NSWindowStyleMask::FullSizeContentView;
    // SAFETY: AppKit is running on the main thread. Retained handles own the
    // window until GPUI detaches its view, including during the close callback.
    let window = unsafe {
        let window = NSWindow::initWithContentRect_styleMask_backing_defer(
            NSWindow::alloc(mtm),
            NSRect::new(NSPoint::ZERO, size),
            style,
            NSBackingStoreType::Buffered,
            false,
        );
        window.setReleasedWhenClosed(false);
        window
    };
    window.setTitle(&NSString::from_str("Blue"));
    window.setTitleVisibility(NSWindowTitleVisibility::Hidden);
    window.setTitlebarAppearsTransparent(true);
    window.setTabbingMode(NSWindowTabbingMode::Disallowed);
    window.setAcceptsMouseMovedEvents(true);
    if let Some(min) = params.window_min_size {
        window.setContentMinSize(NSSize::new(min.width.to_f64(), min.height.to_f64()));
    }
    if let Some(screen) = window.screen() {
        let screen = screen.frame();
        let origin = NSPoint::new(
            screen.origin.x + params.bounds.origin.x.to_f64(),
            screen.origin.y + screen.size.height - params.bounds.origin.y.to_f64() - size.height,
        );
        window.setFrame_display(NSRect::new(origin, size), false);
    }
    window
}

pub fn run() {
    let mtm = MainThreadMarker::new().expect("AppKit requires the main thread");
    autoreleasepool(|_| {
        let app = NSApplication::sharedApplication(mtm);
        let host = Host::alloc(mtm).set_ivars(OnceCell::new());
        // SAFETY: NSObject's designated initializer, after setting our ivars.
        let host: Retained<Host> = unsafe { msg_send![super(host), init] };
        app.setDelegate(Some(ProtocolObject::from_ref(&*host)));
        app.setActivationPolicy(NSApplicationActivationPolicy::Regular);
        app.run();
    });
}

fn mount(cx: &mut gpui::App) -> Retained<NSView> {
    crate::open_browser(cx)
        .update(cx, |_, window, _| {
            let (view, _) = crate::glass::views(window).expect("mounted GPUI view");
            objc2::Message::retain(view)
        })
        .unwrap()
}

fn show(view: &NSView) {
    let window = view.window().unwrap();
    window.setInitialFirstResponder(Some(view));
    window.makeKeyAndOrderFront(None);
    assert!(window.makeFirstResponder(Some(view)));
}

fn checking() -> bool {
    std::env::var_os("BLUE_HOST_CHECK").is_some()
}

// Run only in the explicit host smoke test. Drive AppKit outside GPUI borrows,
// since native resize and close notifications can call back synchronously.
fn smoke_test(cx: &mut gpui::App, view: Retained<NSView>) {
    use objc2_app_kit::NSTextField;
    use std::time::Duration;
    cx.spawn(async move |cx: &mut gpui::AsyncApp| {
        let delay = || cx.background_executor().timer(Duration::from_millis(300));
        delay().await;
        let mtm = view.mtm();
        let app = NSApplication::sharedApplication(mtm);
        let window = view.window().unwrap();
        let content = window.contentView().unwrap();
        assert!(window.delegate().is_some());
        assert!(app.delegate().is_some());
        cx.update(|cx| {
            assert_eq!(cx.windows().len(), 1);
            assert_eq!(cx.active_window(), cx.windows().first().copied());
            assert_eq!(cx.window_stack().unwrap(), cx.windows());
        });
        let field = NSTextField::initWithFrame(
            NSTextField::alloc(mtm),
            NSRect::new(NSPoint::new(360., 160.), NSSize::new(240., 32.)),
        );
        content.addSubview(&field);
        assert!(window.makeFirstResponder(Some(&field)));
        assert!(field.currentEditor().is_some());
        assert!(window.makeFirstResponder(Some(&view)));
        assert!(field.currentEditor().is_none());
        let responder = window.firstResponder().unwrap();
        assert_eq!(
            Retained::as_ptr(&responder).cast::<NSView>(),
            Retained::as_ptr(&view)
        );
        window.setContentSize(NSSize::new(960., 620.));
        delay().await;
        assert_eq!(view.frame().size, content.bounds().size);
        assert_eq!(view.frame().size, NSSize::new(960., 620.));
        cx.update(|cx| {
            cx.windows()[0]
                .update(cx, |_, window, _| {
                    assert_eq!(
                        window.viewport_size(),
                        gpui::size(gpui::px(960.), gpui::px(620.))
                    );
                })
                .unwrap();
        });
        window.close();
        delay().await;
        assert!(cx.update(|cx| cx.windows().is_empty()));
        assert!(view.window().is_none());
        assert!(field.window().is_some());
        assert_eq!(content.subviews().count(), 1);
        assert!(window.delegate().is_some());
        let second = cx.update(mount);
        show(&second);
        delay().await;
        assert_eq!(cx.update(|cx| cx.windows().len()), 1);
        second.window().unwrap().close();
        delay().await;
        assert!(cx.update(|cx| cx.windows().is_empty()));
        eprintln!("BLUE_HOST_CHECK passed");
        app.terminate(None);
    })
    .detach();
}
