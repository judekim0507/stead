//! Test hook: replays pointer and key input from `BLUE_SCRIPT` through the
//! window's real event dispatch, for checking drags frame by frame (the
//! desktop driver's synthetic drags lose most of their moves). Does nothing
//! unless the variable is set.
//!
//! Commands, `;`-separated, coordinates in window points:
//! `wait <ms>`, `down <x> <y> [shift]`, `move <x> <y> <ms>`, `up`, `key <keystroke>`
//! (e.g. `key cmd-t`, `key escape`), and a two-finger trackpad gesture at
//! `x y` travelling `dx dy` points over `ms`, the fingers then lifting:
//! `swipe <x> <y> <dx> <dy> <ms> [ease] [hold] [momentum]` (`ease` slows the
//! fingers before they lift; `hold` keeps them down until `lift <x> <y>`;
//! `momentum` follows with AppKit's glide).
//!
//! `BLUE_SCRIPT="wait 1500; down 130 333; move 130 222 600; wait 400; up"`
//!
//! `checkpoint <name>` logs sidebar state to compare hosted and standalone runs.
//! Timers stretch while the window is covered (macOS slows its frames).

use std::time::Duration;

use gpui::{
    App, AsyncApp, KeyDownEvent, Keystroke, Modifiers, MouseButton, MouseDownEvent, MouseMoveEvent,
    MouseUpEvent, PlatformInput, ScrollDelta, ScrollWheelEvent, TouchPhase, point, px,
};

/// The interval before the physics clamp, excluding the first frame after
/// idle. This measures render callbacks, not GPU presentation.
pub fn trace_frame(elapsed: Duration) {
    static ENABLED: std::sync::LazyLock<bool> =
        std::sync::LazyLock::new(|| std::env::var_os("BLUE_TRACE_FRAMES").is_some());
    if *ENABLED {
        eprintln!("FRAME_US {}", elapsed.as_micros());
    }
}

pub fn run(cx: &mut App) {
    let Ok(script) = std::env::var("BLUE_SCRIPT") else {
        return;
    };
    cx.spawn(async move |cx: &mut AsyncApp| {
        let mut at = (0f32, 0f32);
        let mut held = false;
        let mut modifiers = Modifiers::default();
        for command in script.split(';') {
            let words: Vec<&str> = command.split_whitespace().collect();
            let num = |i: usize| {
                words
                    .get(i)
                    .and_then(|w| w.parse::<f32>().ok())
                    .unwrap_or(0.)
            };
            match words.first().copied() {
                Some("checkpoint") => cx.update(|cx| {
                    let handle = cx.windows()[0]
                        .downcast::<crate::browser::Browser>()
                        .unwrap();
                    let name = words.get(1).unwrap_or(&"state");
                    eprintln!("CHECK {name} {}", handle.read(cx).unwrap().script_state());
                }),
                Some("wait") => {
                    cx.background_executor()
                        .timer(Duration::from_millis(num(1) as u64))
                        .await
                }
                Some("down") => {
                    at = (num(1), num(2));
                    held = true;
                    modifiers = Modifiers {
                        shift: words.get(3) == Some(&"shift"),
                        ..Default::default()
                    };
                    send(
                        cx,
                        PlatformInput::MouseDown(MouseDownEvent {
                            button: MouseButton::Left,
                            position: point(px(at.0), px(at.1)),
                            modifiers,
                            click_count: 1,
                            first_mouse: false,
                        }),
                    );
                }
                Some("move") => {
                    let to = (num(1), num(2));
                    let ms = num(3).max(16.);
                    let steps = (ms / 8.).ceil() as usize;
                    let from = at;
                    for k in 1..=steps {
                        let t = k as f32 / steps as f32;
                        at = (from.0 + (to.0 - from.0) * t, from.1 + (to.1 - from.1) * t);
                        send(
                            cx,
                            PlatformInput::MouseMove(MouseMoveEvent {
                                position: point(px(at.0), px(at.1)),
                                pressed_button: held.then_some(MouseButton::Left),
                                modifiers: Modifiers::default(),
                            }),
                        );
                        cx.background_executor()
                            .timer(Duration::from_millis(8))
                            .await;
                    }
                }
                Some("up") => {
                    held = false;
                    send(
                        cx,
                        PlatformInput::MouseUp(MouseUpEvent {
                            button: MouseButton::Left,
                            position: point(px(at.0), px(at.1)),
                            modifiers,
                            click_count: 1,
                        }),
                    );
                }
                Some("swipe") => {
                    let position = point(px(num(1)), px(num(2)));
                    let (dx, dy, ms) = (num(3), num(4), num(5).max(16.));
                    let flags = &words[words.len().min(6)..];
                    let ease = flags.contains(&"ease");
                    // `hold`: the fingers stay down; `lift` lifts them later.
                    let hold = flags.contains(&"hold");
                    let steps = (ms / 8.).ceil() as usize;
                    let at = |k: usize| {
                        let t = k as f32 / steps as f32;
                        if ease { 1. - (1. - t) * (1. - t) } else { t }
                    };
                    let scroll = |phase, ddx: f32, ddy: f32| {
                        PlatformInput::ScrollWheel(ScrollWheelEvent {
                            position,
                            delta: ScrollDelta::Pixels(point(px(ddx), px(ddy))),
                            modifiers: Modifiers::default(),
                            touch_phase: phase,
                        })
                    };
                    send(cx, scroll(TouchPhase::Started, 0., 0.));
                    for k in 1..=steps {
                        let f = at(k) - at(k - 1);
                        send(cx, scroll(TouchPhase::Moved, dx * f, dy * f));
                        cx.background_executor()
                            .timer(Duration::from_millis(8))
                            .await;
                    }
                    if !hold {
                        send(cx, scroll(TouchPhase::Ended, 0., 0.));
                    }
                    // `momentum`: AppKit's glide after a flick, as moves
                    // after the end, decaying over about a second.
                    if flags.contains(&"momentum") {
                        let mut v = dx / steps as f32;
                        for _ in 0..60 {
                            v *= 0.93;
                            send(cx, scroll(TouchPhase::Moved, v, 0.));
                            cx.background_executor()
                                .timer(Duration::from_millis(16))
                                .await;
                        }
                    }
                }
                Some("lift") => {
                    send(
                        cx,
                        PlatformInput::ScrollWheel(ScrollWheelEvent {
                            position: point(px(num(1)), px(num(2))),
                            delta: ScrollDelta::Pixels(point(px(0.), px(0.))),
                            modifiers: Modifiers::default(),
                            touch_phase: TouchPhase::Ended,
                        }),
                    );
                }
                Some("key") => {
                    if let Ok(keystroke) = Keystroke::parse(words.get(1).copied().unwrap_or("")) {
                        send(
                            cx,
                            PlatformInput::KeyDown(KeyDownEvent {
                                keystroke,
                                is_held: false,
                                prefer_character_input: false,
                            }),
                        );
                    }
                }
                _ => {}
            }
        }
    })
    .detach();
}

fn send(cx: &mut AsyncApp, event: PlatformInput) {
    cx.update(|cx| {
        if let Some(window) = cx.windows().first() {
            window
                .update(cx, |_, window, cx| {
                    window.dispatch_event(event, cx);
                })
                .ok();
        }
    });
}
