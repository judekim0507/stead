# gpui-ce, vendored for blue

Upstream https://github.com/gpui-ce/gpui-ce at `413f6da437c4d845405b188893e4dcae835bbdef`
(Apache-2.0, see LICENSE files), copied without `.git`. Local changes are described below.

## Masked backdrop blur

GPUI's blur has a single radius, so a progressive blur could only be faked with
strips of rising radius, which show steps and seams. This adds:

- `Filter::MaskedBlur { radius, from, to }` / `ScaledFilter::MaskedBlur` (`gpui/src/style.rs`)
  and `Styled::backdrop_blur_masked(radius, from, to)` (`gpui/src/styled.rs`): a backdrop
  blur faded in along the element's height, none at `from`, full at `to` (fractions).
- `BackdropFilter::vertical_mask` (`gpui/src/scene.rs`): that ramp in framebuffer rows.
- `BlurUniforms::{mask_from, mask_to}` in place of two padding words, and `blur_mask`
  in the composite shader (`gpui_render/src/shaders/filters.rs`): the composite's
  coverage is multiplied by a smoothstep between the two rows. Equal rows mean no mask.
- `BlurUniforms::composite(.., mask)` and `FilterCompositeParameters::mask`
  (`gpui_render/src/blur.rs`); the Metal, WGPU and DirectX renderers pass the backdrop
  filter's mask, and none for content filters.

Stacking a few masked blurs with growing radii gives a smooth variable-radius blur.

## Cancelled scroll phase

`gpui_macos/src/events.rs` mapped AppKit's `NSEventPhase::Cancelled` (fingers
that rested on the trackpad and lifted without scrolling) to `TouchPhase::Moved`,
so a gesture that caught a moving view never ended. It now maps to
`TouchPhase::Cancelled`.

## Hosted AppKit windows

On macOS, `gpui_platform::MacPlatform::hosted` takes a provider of retained,
distinct normal windows. The embedding app starts AppKit, configures its own
delegates, and controls window visibility, activation and termination. Call
`Application::run` after AppKit launches and retain the returned handle.
The provider must leave `releasedWhenClosed` off and supply a stable full-size
content view. GPUI attaches its Metal view there. AppKit notifications on the
child relay window changes without replacing the host's delegate. The child
owns the GPUI state ivar. The host window has none.

Hosted windows subscribe to the existing shared display link on demand via
`PlatformWindow::frame_waker`. A tick with no further demand unsubscribes.
Closing cancels the subscription and detaches the child. Dropping GPUI
does not close a host window. Standalone windows retain their usual loop.

From Blue, run `cargo run -- --hosted` or `tools/check-host.sh` for the macOS
fixture. The latter opens temporary foreground windows, exercises native focus,
resize, closure and reopening, then compares the same sidebar script in both
modes. Keep the windows uncovered. The printed directory contains states,
window captures, logs, animation callback intervals and two idle samples of
cumulative CPU time and RSS in KiB. These debug timings exclude the first
frame after idle and do not measure GPU presentation or input latency.

## Hosted AppKit sidebars

Use `gpui_platform::MacPlatform::hosted_view` for a sidebar. The provider
returns a retained, dedicated NSView already attached to its host NSWindow.
Use one mount per window, keep `releasedWhenClosed` off and let the container
autoresize its subviews. The host controls the sidebar frame, the window and
its commands. GPUI installs one Metal child with local pointer coordinates,
its own tracking area and accessibility subtree. It accepts shortcuts only
while that child is first responder.

On teardown, invoke `window.remove_window()` from an update before releasing
the native container. Closing the host or removing the container first stops
frame requests and schedules removal on the next main-thread turn. Wait for
that turn before remounting in the same NSWindow.

The offscreen fixture checks focus alongside an NSTextView, title and size
ownership, local mouse positions after resize, and all three teardown paths.
Run `cargo run -p gpui_ce_macos --example hosted_view` from this vendored
workspace on macOS. This checks AppKit integration independently of Chromium.

## Hosted X11 windows

On Linux, `gpui_platform::hosted_x11(parent)` returns a platform and a
`HostedLoop`. Each GPUI window is created as a child of the X window `parent`
returns, which another program (or another connection in this one) owns.
`Application::run` returns at once: the embedding app's loop watches
`HostedLoop::fd()` and calls `HostedLoop::dispatch()` when it is readable.
Window refreshes tick on a timerfd there, since calloop's timers have no file
descriptor. A click focuses the child, as no window manager does. The host
sizes the child; GPUI follows its ConfigureNotify. Wayland has no equivalent.

From Blue, `cargo run -- --hosted` on Linux runs `src/host_linux.rs`, an X11
stand-in for Chromium that owns the top-level window and the loop.
