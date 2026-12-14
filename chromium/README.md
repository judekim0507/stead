# Stead on Apple silicon

The browser uses the full ungoogled Chromium macOS source release pinned in
[lock.json](lock.json). Chromium owns the application, native window, web
content, extensions and tab model. A Rust dynamic library mounts the GPUI
sidebar in a dedicated child view. The standalone prototype stays available
with `cargo run -- --hosted`.

## Open an existing build

Run `tools/stead-run.sh` to use the GPUI sidebar and the isolated profile.
The packaged bundle also enables GPUI by default. Direct launch uses the
app's own macOS data directory. Pass `--disable-stead-shell` for stock UI.
macOS asks before Stead reads its Keychain key, Stead Blue Development
Safe Storage, and web loads wait on that dialog. `tools/stead-package.sh`
signs with your Apple Development identity when you have one; choose Always
Allow once and rebuilds stop asking. Ad-hoc builds (no identity, or
`STEAD_SIGN_IDENTITY=-`) change signature every time, so macOS asks again.
`tools/check-stead.sh` verifies the profile owner loaded the packaged GPUI
library and started a renderer. The full build runs this check with `--open`.

## Build and launch

On a Mac with Xcode, the 26.5 Command Line Tools SDK, Metal tools, Rust,
uv, Ninja, GNU patch, coreutils and xz, run from the repository root.

```sh
tools/stead-build.sh --open
```

For a build that survives closing the terminal use the following command
instead. It prints the log location. Only run one build at a time.

```sh
python3 tools/chromium-background.py --stead --open
```

Add `--release` (`tools/stead-build.sh --release --open`) for the build to
measure and ship: Chrome's official build with ThinLTO, Chrome's and V8's PGO
profiles (pinned in [lock.json](lock.json) and fetched once) and DCHECKs off.
Without it the build is for daily work: faster to rebuild, but with DCHECKs
on and none of those optimizations, so pages run slower than in Chrome.
Switching between the two rebuilds everything, and the release link needs
much more time and memory.

The build reuses a single Ninja tree under `target/chromium/mac/build/src`.
Keep it between builds. Ninja stops below 20 GiB free. The first build takes
hours. The first command below rebuilds and exercises only the GPUI library.
Quit the previous test browser before reopening an updated app.

```sh
tools/stead-library.sh
tools/stead-package.sh --shell-only
tools/stead-run.sh
```

The launcher opens `target/Stead.app` using `target/chromium/profile`.
Treat this directory as disposable development data. The macOS bundle,
default data directory and Keychain entry have separate development names.
Run the same app without `--stead-shell` for comparison with the stock UI.

```sh
open -na "$PWD/target/Stead.app" --args --no-first-run --no-default-browser-check \
  --user-data-dir="$PWD/target/chromium/control"
```

## Development scope

This is an ad-hoc signed build. It has no updater or Google Safe Browsing
service. Use test pages and test accounts. Precompiled headers are off. Only
a `--release` build is fit for performance comparisons with Chrome.

The GPUI sidebar owns the tab strip, navigation controls and address field.
Click the address or press ⌘L to edit it. The system text editor overlays that
field during editing. Chromium resolves submitted text with the profile's
omnibox model. The sliders open site information. The sidebar button
collapses to the left edge. Move to that edge or press ⌘L to reopen it.

The bottom plus creates another space. Each space remembers its selected
tab and scroll offset within this window. Pins are visible across its spaces.
Space membership currently lasts for the window's lifetime. Saved rows,
profile switching across spaces and cross-window pin sharing remain in
[the plan](../PLAN.md).

The sidebar sends commands through
[the ABI](adapter/files/chrome/browser/ui/views/stead/stead_shell_abi.h).
The host posts the commands and sends authoritative state back after tab
changes. Only changed favicon bitmaps cross the bridge. Page frames stay in
Chromium's compositor.

`cargo test --locked` exercises the Rust model. `tools/check-shell.sh` takes
a path to the built library and runs the AppKit lifecycle test. That test
uses sample data and requires a logged-in desktop. It can run before Chromium
finishes compiling.
