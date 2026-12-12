# blue

An Arc-like browser UI experiment on GPUI CE (no web engine yet). macOS.

- Run: `cargo run`. Test: `cargo test` (scroll physics in `src/elastic.rs`).
- Agents: the owner keeps the app open to review it. Launch it detached so it
  outlives the agent's shell: `(nohup ./target/debug/blue > /tmp/blue.log 2>&1 &)`.
  After a rebuild, relaunch it at once; never leave it closed.
- gpui-ce is vendored at `vendor/gpui-ce` (upstream rev `413f6da`), patched with a
  masked backdrop blur (`backdrop_blur_masked`); see `vendor/gpui-ce/BLUE.md`. The
  0.3.0 crates.io release also deadlocks on macOS when a window opens in the `run`
  callback; this rev has the fix.
- `assets/favicons/<host>.png` are demo favicons, looked up by host.
- Elastic scrolling constants come from longbridge/gpui-kit#3500, measured
  against a native `NSScrollView`; keep them unless re-measured.
- Edge fades (`edge_fade` in `src/browser.rs`): stacked `backdrop_blur_masked`
  layers with staggered smooth masks. Never single-radius strips or unmasked
  stacked layers: both show steps and seams.
- Drag testing: the desktop driver's background drags drop most moves and
  report screen coordinates. Script input instead with `BLUE_SCRIPT` (see
  `src/script.rs`) and capture with `screencapture -x -o -l <window id>`.
- Dragging (`// Dragging` in `src/browser.rs`): items keep stable ids and
  draw at spring-driven slots; a drag only opens a gap at its target, and the
  dropped item lands by snapping its springs to where it was let go.
- Selection glass (`glass_top`/`glass_bottom` in `src/browser.rs`): one pane
  over the selected run of tabs (`selection` to the shift-clicked `extent`).
  It only springs when growing or shrinking over tabs it already covers;
  anywhere else it appears in place. No gliding between tabs.
- Space swiping (`on_scroll` in `src/browser.rs`): one axis per two-finger
  gesture, picked from its first few points. Across drags the `strip` of
  spaces 1:1, rubber-banded past the ends; release projects its speed to
  pick a space and springs there carrying it. One space per swipe, however
  fast, yet swipe after swipe chains on: a swipe's range is ±1 from the
  space the strip rests on or, caught sliding, the one it heads to
  (`turn_from`). Never base it on the sliding turn's start, or hold it on
  time or momentum: a stale start space lets one swipe reach two away.
  Release speed is capped so the spring never overshoots, and pulling past
  a neighbour gives only `TURN_GIVE`. `BLUE_TRACE=1` logs gestures,
  releases and turns; `BLUE_SCRIPT`'s `swipe` command scripts trackpad
  gestures. Captures go stale while another window
  covers the app; check state with logs then.
- Windows: AppKit code lives behind `cfg(target_os = "macos")` (`src/glass/`,
  the window background in `main.rs`); elsewhere GPUI paints the ground.
  Type-check from this Mac with rustup's toolchain (Homebrew's lacks the
  target) and `llvm-rc` on PATH:
  `GPUI_RENDER_ALLOW_MISSING_DXBC=1 PATH=/opt/homebrew/opt/llvm/bin:$PATH
  CARGO_TARGET_DIR=target/win-check RUSTC=~/.rustup/toolchains/1.96.1-aarch64-apple-darwin/bin/rustc
  ~/.rustup/toolchains/1.96.1-aarch64-apple-darwin/bin/cargo check --target x86_64-pc-windows-msvc`.
  The first run fails in gpui's manifest step; symlink
  `vendor/gpui-ce/crates/gpui/resources/windows` to `out/resources/windows`
  in the gpui-ce build dir it names, then rerun.
