// Exercise the same dynamically loaded ABI as the browser, with an AppKit
// text field standing in for the sibling Chromium view.
#import <Cocoa/Cocoa.h>
#include <dlfcn.h>
#include "chrome/browser/ui/views/stead/stead_shell_abi.h"

static int sent, pageInfo, collapse, ranges;
static void sendCommand(void *context, const char *action, uint64_t id, const char *value) {
    assert(context == &sent && value);
    NSLog(@"command %s %llu", action, id);
    if (!strcmp(action, "omnibox") && id == 19) sent++;
    if (!strcmp(action, "page-info") && id == 19) pageInfo++;
    if (!strcmp(action, "collapse")) collapse++;
    if (!strcmp(action, "select")) {
        if (id != 19 || strcmp(value, ranges == 0 ? "19,30" : "19")) abort();
        ranges++;
    }
}

static void clickWithFlags(NSWindow *window, NSView *view, NSPoint point, NSEventModifierFlags flags) {
    NSPoint location = [view convertPoint:point toView:nil];
    for (int i = 0; i < 2; ++i) {
        NSEvent *event = [NSEvent mouseEventWithType:i ? NSEventTypeLeftMouseUp : NSEventTypeLeftMouseDown
            location:location modifierFlags:flags timestamp:NSProcessInfo.processInfo.systemUptime
            windowNumber:window.windowNumber context:nil eventNumber:i+1 clickCount:1 pressure:1];
        [window sendEvent:event];
    }
}

static void click(NSWindow *window, NSView *view, NSPoint point) {
    clickWithFlags(window, view, point, 0);
}

int main(int argc, char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        [NSApp finishLaunching];
        void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
        if (!lib) { fprintf(stderr, "%s\n", dlerror()); return 1; }
        SteadMountV1Fn mount = dlsym(lib, STEAD_MOUNT_V1_SYMBOL);
        SteadSyncV1Fn sync = dlsym(lib, STEAD_SYNC_V1_SYMBOL);
        SteadUnmountV1Fn unmount = dlsym(lib, STEAD_UNMOUNT_V1_SYMBOL);
        void (*favicon)(uint64_t, uint64_t, const uint8_t *) = dlsym(lib, "stead_favicon_v1");
        assert(mount && sync && unmount && favicon);
        NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(200,180,810,600)
            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
            backing:NSBackingStoreBuffered defer:NO];
        window.releasedWhenClosed = NO;
        window.acceptsMouseMovedEvents = YES;
        window.title = @"Stead shell integration test";
        NSView *parent = [[NSView alloc] initWithFrame:NSMakeRect(10,10,236,570)];
        NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(350,300,320,28)];
        [window.contentView addSubview:parent];
        [window.contentView addSubview:field];
        [window makeKeyAndOrderFront:nil];
        [NSApp activateIgnoringOtherApps:YES];
        assert([window makeFirstResponder:field]);
        NSResponder *before = window.firstResponder;
        uint64_t id1 = mount((__bridge void *)parent, &sent, sendCommand);
        assert(id1 && window.firstResponder == before);
        assert(!mount((__bridge void *)parent, &sent, sendCommand));
        const char *tabs = "{\"active\":19,\"can_go_back\":true,\"can_go_forward\":false,\"tabs\":["
            "{\"id\":4,\"title\":\"Pinned\",\"url\":\"https://example.net\",\"pinned\":true,\"loading\":false},"
            "{\"id\":19,\"title\":\"A live tab\",\"url\":\"https://example.org/path\",\"pinned\":false,\"loading\":false},"
            "{\"id\":30,\"title\":\"日本語\",\"url\":\"https://example.com\",\"pinned\":false,\"loading\":true}]}";
        uint8_t pixels[32*32*4];
        for (size_t i=0; i<sizeof(pixels); i+=4) {
            pixels[i] = 255;
            pixels[i+1] = 140;
            pixels[i+2] = 64;
            pixels[i+3] = 255;
        }
        favicon(id1, 19, pixels);
        sync(id1, tabs);
        sync(id1, tabs);
        sync(id1, "{");
        fprintf(stderr, "WINDOW %ld\n", (long)window.windowNumber);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1200*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
            assert(window.firstResponder == before);
            NSView *child = parent.subviews.lastObject;
            assert(child && NSEqualRects(child.frame, parent.bounds));
            click(window, parent, NSMakePoint(100, parent.bounds.size.height-64));
            assert(sent == 1);
            click(window, parent, NSMakePoint(210, parent.bounds.size.height-62));
            assert(pageInfo == 1 && sent == 1);
            // Shift-click the second regular row, then shrink to the anchor.
            // The pinned tile must not appear in either selection.
            clickWithFlags(window, parent, NSMakePoint(100, parent.bounds.size.height-207), NSEventModifierFlagShift);
            clickWithFlags(window, parent, NSMakePoint(100, parent.bounds.size.height-169), NSEventModifierFlagShift);
            if (ranges != 2) abort();
            click(window, parent, NSMakePoint(124, parent.bounds.size.height-22));
            if (collapse != 1 || sent != 1 || pageInfo != 1) abort();
            assert(!child.acceptsFirstResponder && window.firstResponder == before);
            [parent setFrameSize:NSMakeSize(301,480)];
            assert(NSEqualRects(child.frame, parent.bounds));
            favicon(id1, 19, NULL);
            sync(id1, tabs);
            unmount(id1);
            unmount(id1);
            sync(id1, tabs);
            assert(!child.superview && parent.subviews.count == 0);
            assert([window makeFirstResponder:field]);
            uint64_t id2 = mount((__bridge void *)parent, &sent, sendCommand);
            assert(id2 && id2 != id1);
            sync(id2, tabs);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400*NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
                unmount(id2);
                assert(!parent.subviews.count && field.window == window && window.visible);
                [window close];
                fprintf(stderr, "STEAD_SHELL_CHECK passed\n");
                [NSApp terminate:nil];
            });
        });
        [NSApp run];
    }
}
