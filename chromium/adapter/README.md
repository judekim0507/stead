# Stead Chromium adapter

The Chromium side of the GPUI sidebar for ungoogled Chromium **159.0.8154.58** on macOS. The sidebar is hosted in normal tabbed windows only. Chromium owns the native window, event loop, omnibox model, prompts and page. GPUI owns the visible browser controls.

## Layout of this directory

| Path | What it is |
| --- | --- |
| `files/chrome/browser/ui/views/stead/` | New sources, copied verbatim into the Chromium tree |
| `patches/0001-stead-sidebar-browser-view.patch` | Edits to `BrowserView`, the layout delegate and `frame/BUILD.gn` (`patch -p1`) |
| `install.sh` | Copies the sources and applies the patch. Idempotent, with `--check` and `--uninstall` |
| `stage_shell.sh` | Copies a `libstead_shell.dylib` into `App.app/Contents/Frameworks` and signs it |
| `testing/` | A mock shell dylib and a standalone test of the verifier and C ABI. Needs no Chromium build |

## Install and build

```sh
SRC=target/chromium/mac/build/src
chromium/adapter/install.sh "$SRC" --check   # files: absent, patch: clean
chromium/adapter/install.sh "$SRC"           # after the ungoogled patches
autoninja -C "$SRC/out/Default" chrome unit_tests
"$SRC/out/Default/unit_tests" --gtest_filter='SteadSidebarModelTest.*'
```

`--uninstall` reverses the patch and removes `chrome/browser/ui/views/stead`. New GN targets are `//chrome/browser/ui/views/stead` (with `:model` and `:verify`) and `:unit_tests`. `frame:browser_view` and `frame:unit_tests` depend on them on macOS.

## Run

```sh
chromium/adapter/testing/run_tests.sh /tmp/stead-mock     # builds an ad-hoc signed mock too
chromium/adapter/stage_shell.sh "$SRC/out/Default/Chromium.app" /tmp/stead-mock/Frameworks/libstead_shell.dylib
"$SRC/out/Default/Chromium.app/Contents/MacOS/Chromium" --stead-shell \
  --user-data-dir=/tmp/stead-profile 2>&1 | grep -i stead
```

For the real shell, use `tools/stead-build.sh --open`. A packaged bundle opts in with the `SteadShell` Info.plist key. A raw Chromium build requires `--stead-shell`. The `--disable-stead-shell` switch overrides both.

## What the patch does

- `BrowserView::AddedToWidget()` mounts the sidebar in normal tabbed windows. Teardown precedes tab destruction.
- The layout delegate leaves an 8-point inset around the web surface and reserves the sidebar width at the leading edge. Chromium clips the live page to corners concentric with the window (`outer - 8`, i.e. 12pt on macOS 26's 20pt window).
- The 44-point GPUI navigation row shares space with the Mac traffic lights. A transient AppKit editor sits over the GPUI address field. Submission uses Chromium's omnibox classifier. Page info anchors at the sliders.
- The stock toolbar and tab strip stay out of layout. A failed mount restores the stock window. Content fullscreen removes the sidebar and page insets.

## Spaces

All spaces in a regular window use one `BrowserView` and one `TabStripModel`. Each tab's `WebContents` belongs to the Chromium profile chosen when its space was created. Sharing is opt-in. A tab using a different profile from the window keeps that profile alive. Navigation, autocomplete and extension tab access use the tab's browser context. Private windows stay within their own context.

The window's profile owns session restore and recently closed tabs, including URLs from other spaces. Tabs carry both `stead.space` and `stead.profile` so restore can load the right profile before creating the page. Old `stead.group` windows import into one strip. A missing profile must never cause a URL to open using another space's data. The window's own profile must keep at least one space while the window is open.

### Checking space isolation on macOS

Start a separate instance with a fresh data directory. Use the same directory and flags for the restart check.

```sh
data=$(mktemp -d "${TMPDIR:-/tmp}/stead-spaces.XXXXXXXX")
open -na "$PWD/target/Stead.app" --args --stead-shell --user-data-dir="$data" \
  --use-mock-keychain --no-first-run --no-default-browser-check --restore-last-session
# Once the test browser is running
owner=$(readlink "$data/SingletonLock")
pid=${owner##*-}
```

1. Open a local HTTP page in Personal and set a persistent cookie and local storage value. Use **+** to create Work. Leave sharing unchecked. Check that the same origin starts empty in Work, then set different values there.
2. Create Shared from Settings and explicitly share Work's data. Check that Shared sees Work's values. Give each space a different page title. Save a dummy password in Work's settings and check that only Work and Shared list it.
3. Switch by dot, trackpad swipe and Settings. Inspect the layer-zero browser window for the test PID with `CGWindowListCopyWindowInfo`. The window number should stay constant and onscreen throughout. Check that each space recovers its own tab selection.
4. Open a link in a new tab, close and reopen it, then quit just the test instance and restart. Check cookies, history, tab membership and the selected space again. Delete the separate profile's last space and check that its tabs close without closing the window.

## Host lifecycle

1. **Reserve.** The host reserves the strip at once, so a successful mount does not shift the page.
2. **Verify and load.** The UI thread resolves `<outer bundle>/Contents/Frameworks/libstead_shell.dylib`. A worker verifies the signature, then the UI thread loads the library once per process. No switch value, environment variable or preference can change the path.
3. **Mount.** Back on the UI thread, the host attaches an empty `NSView` and calls `stead_mount_v1`. Zero, or any earlier failure, logs `Stead shell: …` and tears down with a relayout.
4. **Sync.** The host observes the window's `TabStripModel`. It pushes a full snapshot right after mount, then one coalesced snapshot per task, skipping identical JSON.
5. **Actions.** `send` copies its strings and posts `HandleAction` bound to a `WeakPtr`. It never runs inline. Mutating actions are ignored while the tab strip is not editable (a Chromium tab drag, or closing all tabs).

## Library acceptance rules (`stead_shell_verify.mm`)

- The file must be a regular file whose real path is directly inside the real `Frameworks` directory. Symlinks are refused.
- It must not be group- or world-writable.
- It must pass `SecStaticCodeCheckValidity` with strict validation across all architectures.
- If the running app has a team identifier, the library's leaf certificate must belong to the same team (anchor Apple generic). If the app is ad-hoc or unsigned, as in local builds, any valid signature is accepted, including the ad-hoc signature that cargo's linker adds on arm64.

`sign_and_package_app.sh` signs the app with `--options library`. Stage the dylib **before** that script seals the app, signed with the same identity (`stage_shell.sh <app> <dylib> "Developer ID Application: …"`). Staging into an app that is already sealed breaks its seal; re-sign the app afterwards. A plain ninja output needs no re-signing.

## Checks

Run `tools/check-shell.sh target/release/libstead_shell.dylib` for the real
GPUI mount, address, site controls, collapse, resizing and teardown checks.
Use `testing/run_tests.sh` for the mock and library verification tests.

## Limitations

- macOS only. The `stead` GN target asserts `is_mac`; other platforms compile the patch to a zero width.
- The sidebar sits at the left in RTL UI too; mirroring is not handled.
- Chromium surfaces painted inside the window are clipped where the native strip covers them. Tab-drag images and an in-window WebUI omnibox popup are examples. Extension and permission bubble placement still needs coverage with the stock toolbar hidden.
- Focus moves into the sidebar through AppKit (first responder). Chromium's `FocusManager` does not track focus inside it.
- `navigate` applies URL fixup only. It refuses `javascript:`. Interactive address submission uses the separate omnibox path and the configured provider. There is no suggestion popup yet.
- Snapshot URLs are cut at 8 KiB.
- The host does not detect a `send` call after `stead_unmount_v1` returns, or from a background thread. The C ABI forbids both.
