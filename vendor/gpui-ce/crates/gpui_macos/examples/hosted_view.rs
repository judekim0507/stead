//! Exercise the embedded platform without activating or showing a host window.
#[cfg(target_os = "macos")]
fn main() {
    use gpui::{
        AppContext, Application, Context, IntoElement, QuitMode, Render, Styled, Window, div,
        point, px, size,
    };
    use gpui_ce_macos::MacPlatform;
    use objc2::{MainThreadMarker, MainThreadOnly, rc::autoreleasepool};
    use objc2_app_kit::{
        NSApplication, NSBackingStoreType, NSEvent, NSEventModifierFlags, NSEventType, NSTextView,
        NSView, NSWindow, NSWindowStyleMask,
    };
    use objc2_foundation::{NSDate, NSPoint, NSRect, NSRunLoop, NSSize, NSString};
    use std::rc::Rc;

    struct Panel;
    impl Render for Panel {
        fn render(&mut self, _: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
            div().size_full()
        }
    }

    let mtm = MainThreadMarker::new().unwrap();
    autoreleasepool(|_| {
        let _app = NSApplication::sharedApplication(mtm);
        // SAFETY: Retained owns the window, including through close.
        let host = unsafe {
            let host = NSWindow::initWithContentRect_styleMask_backing_defer(
                NSWindow::alloc(mtm),
                NSRect::new(NSPoint::ZERO, NSSize::new(720., 600.)),
                NSWindowStyleMask::Titled,
                NSBackingStoreType::Buffered,
                false,
            );
            host.setReleasedWhenClosed(false);
            host
        };
        host.setTitle(&NSString::from_str("Host"));
        let original = host.frame();
        let parent = NSView::initWithFrame(
            NSView::alloc(mtm),
            NSRect::new(NSPoint::new(42., 20.), NSSize::new(250., 400.)),
        );
        let root = host.contentView().unwrap();
        root.addSubview(&parent);
        let sibling = NSTextView::initWithFrame(
            NSTextView::alloc(mtm),
            NSRect::new(NSPoint::new(350., 20.), NSSize::new(300., 400.)),
        );
        root.addSubview(&sibling);
        assert!(host.makeFirstResponder(Some(&sibling)));
        let previous_responder = host.firstResponder().unwrap();
        let platform = MacPlatform::hosted_view({
            let parent = parent.clone();
            move |_| Ok(parent.clone())
        });
        let app = Application::with_platform(Rc::new(platform))
            .with_quit_mode(QuitMode::Explicit)
            .run(|_| {});
        let mount =
            || app.update(|cx| cx.open_window(Default::default(), |_, cx| cx.new(|_| Panel)));
        let handle = mount().unwrap();
        assert!(mount().is_err());
        let child = parent.subviews().objectAtIndex(0);
        assert_eq!(child.frame(), parent.bounds());
        assert!(std::ptr::eq(
            &*previous_responder,
            &*host.firstResponder().unwrap()
        ));
        let key = NSEvent::keyEventWithType_location_modifierFlags_timestamp_windowNumber_context_characters_charactersIgnoringModifiers_isARepeat_keyCode(
            NSEventType::KeyDown, NSPoint::ZERO, NSEventModifierFlags::Command, 0., host.windowNumber(), None, &NSString::from_str("l"), &NSString::from_str("l"), false, 37,
        ).unwrap();
        assert!(!child.performKeyEquivalent(&key));
        assert!(host.makeFirstResponder(Some(&child)));
        assert!(host.makeFirstResponder(Some(&sibling)));
        app.update(|cx| {
            handle.update(cx, |_, window, _| {
                assert_eq!(window.viewport_size(), size(px(250.), px(400.)));
                window.set_window_title("Guest");
                window.resize(size(px(111.), px(222.)));
            })
        })
        .unwrap();
        assert_eq!(host.frame(), original);
        assert_eq!(host.title().to_string(), "Host");
        parent.setFrameSize(NSSize::new(280., 490.));
        assert_eq!(child.frame(), parent.bounds());
        let event = NSEvent::mouseEventWithType_location_modifierFlags_timestamp_windowNumber_context_eventNumber_clickCount_pressure(
            NSEventType::MouseMoved, NSPoint::new(67.,470.), NSEventModifierFlags::empty(), 1., host.windowNumber(), None, 1, 0, 0.
        ).unwrap();
        child.mouseMoved(&event);
        app.update(|cx| {
            handle.update(cx, |_, window, _| {
                assert_eq!(window.viewport_size(), size(px(280.), px(490.)));
                assert_eq!(window.mouse_position(), point(px(25.), px(40.)));
            })
        })
        .unwrap();
        parent.removeFromSuperview();
        NSRunLoop::mainRunLoop().runUntilDate(&NSDate::dateWithTimeIntervalSinceNow(0.1));
        assert_eq!(parent.subviews().count(), 0);
        assert!(mount().is_err());
        root.addSubview(&parent);
        let handle = mount().unwrap();
        app.update(|cx| handle.update(cx, |_, window, _| window.remove_window()))
            .unwrap();
        assert_eq!(parent.subviews().count(), 0);
        assert_eq!(root.subviews().count(), 2);
        assert_eq!(host.frame(), original);
        let _last = mount().unwrap();
        host.close();
        NSRunLoop::mainRunLoop().runUntilDate(&NSDate::dateWithTimeIntervalSinceNow(0.1));
        assert_eq!(parent.subviews().count(), 0);
    });
}

#[cfg(not(target_os = "macos"))]
fn main() {}
