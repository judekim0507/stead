// Stead shell C ABI, version 1.
//
// Implemented by libstead_shell.dylib (Rust, GPUI) and called by Chromium's
// browser process. Every function is called on the main (UI) thread only.
// Strings are UTF-8 and NUL-terminated. They are borrowed for the duration of
// the call; copy anything that has to outlive it.
//
// Lifecycle, per browser window:
//   1. Chromium calls stead_mount_v1() with an empty NSView it owns. The shell
//      attaches its GPUI view to it. Zero means failure; Chromium then removes
//      the view and restores its normal layout.
//   2. Chromium calls stead_sync_v1() with a full JSON snapshot right after a
//      successful mount and after coalesced changes.
//   3. Chromium calls stead_unmount_v1() before it destroys the NSView. After
//      it returns the shell must not call `send` again for that shell id or
//      touch the NSView.
//
// `send(ctx, action, tab_id, value)` delivers user intents. It never runs the
// action synchronously: Chromium copies the arguments and posts a task, so the
// shell may call it from inside its own event handling or from inside
// stead_sync_v1(). `tab_id` 0 means "no tab" (or "the active tab" for the
// navigation actions). `value` may be NULL or "" when unused.
//
// Snapshot JSON:
//   {"tabs":[{"id":u64,"title":string,"url":string,"pinned":bool,
//             "loading":bool,"audible":bool,"muted":bool}],
//    "active":u64,"can_go_back":bool,"can_go_forward":bool}
// "selected" lists selected tab ids in strip order when more than one is
// selected. Otherwise the active tab alone is selected.
// An optional "insecure":true flags an active Chromium security warning.
// An optional "extensions_menu":true: the extensions menu is open.
// An optional "private":true: the window browses privately.
// Tab ids are stable for the life of a tab. "active" is 0 when there is no
// active tab. Favicon changes are delivered separately before sync.
//
// Actions:
//   select(active_tab, "id,id,...")  exact visible range in strip order
//   activate(tab)  close(tab)  new  omnibox  navigate(tab|0, url)  back(tab|0)
//   forward(tab|0) reload(tab|0) stop(tab|0) restore  move(tab, index)
//   pin(tab, "1"|"0")  width(points)  collapse  page-info(tab)
//   extensions(tab, "x,y,w,h")  the extensions menu, from the shell's button
//                               at that rect (points, top-left origin)
// Unknown actions, unknown tabs and malformed values are ignored.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_ABI_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_ABI_H_

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef void (*SteadSendFn)(void* ctx,
                            const char* action,
                            uint64_t tab_id,
                            const char* value);

// uint64_t stead_mount_v1(void* ns_view, void* ctx, SteadSendFn send);
typedef uint64_t (*SteadMountV1Fn)(void* ns_view, void* ctx, SteadSendFn send);
// Stage one changed icon immediately before sync. Pixels are borrowed,
// tightly packed 32 x 32 straight-alpha BGRA8. A null pointer clears it.
typedef void (*SteadFaviconV1Fn)(uint64_t shell_id,
                                 uint64_t tab_id,
                                 const uint8_t* pixels);
// void stead_sync_v1(uint64_t shell_id, const char* json);
typedef void (*SteadSyncV1Fn)(uint64_t shell_id, const char* json);
// void stead_unmount_v1(uint64_t shell_id);
typedef void (*SteadUnmountV1Fn)(uint64_t shell_id);
// Optional: warms the shared Metal device, precompiled shaders and primary
// system font before the first window mounts.
typedef void (*SteadPrewarmV1Fn)(void);

#define STEAD_MOUNT_V1_SYMBOL "stead_mount_v1"
#define STEAD_FAVICON_V1_SYMBOL "stead_favicon_v1"
#define STEAD_SYNC_V1_SYMBOL "stead_sync_v1"
#define STEAD_UNMOUNT_V1_SYMBOL "stead_unmount_v1"
#define STEAD_PREWARM_V1_SYMBOL "stead_prewarm_v1"

#ifdef __cplusplus
}  // extern "C"
#endif

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SHELL_ABI_H_
