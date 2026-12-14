#!/bin/bash
# Full build from a pinned source archive. Pass --open to launch after signing,
# and --release for the optimized build Stead ships (official, ThinLTO, PGO;
# see tools/chromium-configure.py). Switching between the two rebuilds
# everything.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
cd "$root"
work="$root/target/chromium"
export PATH="$work/venv/bin:/opt/homebrew/bin:$PATH"
open=
export STEAD_BUILD=dev
for arg in "$@"; do
    case "$arg" in
        --open) open=1 ;;
        --release) STEAD_BUILD=release ;;
        *) echo "usage: tools/stead-build.sh [--release] [--open]" >&2; exit 2 ;;
    esac
done
caffeinate -i -w $$ &
tools/chromium-prepare.sh
src="$work/mac/build/src"
tools/stead-library.sh
"$root/chromium/adapter/install.sh" "$src"
(cd "$src" && ./out/Default/gn gen out/Default --fail-on-unused-args)
# Fail fast on the integration units before compiling the rest of the engine.
tools/chromium-build.sh \
    obj/chrome/browser/ui/views/stead/stead/stead_shell_library.o \
    obj/chrome/browser/ui/views/stead/stead/stead_sidebar_host.o \
    obj/chrome/browser/ui/views/stead/model/stead_sidebar_model.o \
    obj/chrome/browser/ui/views/stead/verify/stead_shell_verify.o \
    obj/chrome/browser/ui/views/frame/immersive_mode_controller_mac_impl/immersive_mode_controller_mac.o \
    obj/chrome/browser/ui/views/frame/browser_view/browser_view.o \
    obj/chrome/browser/ui/views/frame/browser_view_layout_delegate_impl/browser_view_layout_delegate_impl.o
tools/chromium-build.sh chrome
tools/stead-package.sh
if [[ -n $open ]]; then
    tools/stead-run.sh https://example.com/
    tools/check-stead.sh
fi
