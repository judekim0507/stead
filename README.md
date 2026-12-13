# Stead

A browser built on Chromium, with its interface in Rust and
[GPUI](https://github.com/gpui-ce/gpui-ce). Chromium runs the pages,
profiles, extensions and security model. GPUI draws the shell: the sidebar,
tabs, spaces and address field.

Early and macOS only (arm64).

## Trying the interface (Blue)

The shell runs on its own as **Blue**, with no Chromium build: placeholder
pages stand in for websites, and everything else (tabs, pinning, dragging,
spaces, the sidebar) is the real interface.

You need a Mac, [Rust](https://rustup.rs) 1.85 or later and the Xcode command
line tools (`xcode-select --install`). Then:

```sh
git clone https://github.com/judekim0507/stead.git
cd stead
cargo run --release
```

Liquid Glass needs macOS 26; earlier versions draw a plain highlight instead.

Things to try: drag tabs into the pinned grid and back, shift-click a run of
tabs, swipe two fingers sideways to change spaces, drag the sidebar's edge,
and ⌘S to hide the sidebar, then hover the window's left edge to bring it
back.

## Layout

- `src/`: the GPUI shell. Built as `libstead_shell.dylib` for Stead. It also
  runs on its own as **Blue**, a prototype with placeholder pages
  (`cargo run`).
- `chromium/adapter/`: what Stead adds to an
  [ungoogled-chromium](https://github.com/ungoogled-software/ungoogled-chromium)
  checkout. `files/` holds new sources and `patches/` holds changes to
  Chromium's own. `install.sh <src>` applies both and is safe to re-run.
- `chromium/extensions/`: extensions Stead ships with, pinned by version and
  checksum.
- `tools/`: fetching, building, packaging and running Stead.
- `vendor/gpui-ce/`: GPUI, with the patches described in
  `vendor/gpui-ce/BLUE.md`.
- `PLAN.md`: where this is going.

## Building

```sh
cargo test                       # the shell's tests
cargo run                        # Blue, the standalone prototype

tools/stead-build.sh --open      # Stead: fetch, patch, build, sign and launch
```

After the first full build:

```sh
tools/chromium-build.sh chrome   # incremental Chromium build
tools/stead-library.sh           # rebuild the Rust shell
tools/stead-package.sh           # sign into target/Stead.app (--shell-only for Rust-only changes)
tools/stead-run.sh               # launch with the development profile
```

## License

[MPL-2.0](LICENSE). `vendor/gpui-ce` keeps its own license. The patches
under `chromium/adapter/patches` modify Chromium, which is BSD-licensed.

### Bundled extensions

Stead ships [uBlock Origin](https://github.com/gorhill/uBlock), unmodified,
as its author publishes it for Chromium. It is a separate program under its own
license, [GPL-3.0](https://github.com/gorhill/uBlock/blob/master/LICENSE.txt),
which it carries inside its package. Its source is at
[gorhill/uBlock](https://github.com/gorhill/uBlock), tagged by version; the
version Stead ships is pinned in `chromium/extensions/extensions.tsv`.
