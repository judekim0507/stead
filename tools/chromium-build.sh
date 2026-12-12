#!/bin/bash
# Single incremental tree, no background daemon. Build with an AC-powered Mac.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work="$root/target/chromium"
export PATH="$work/venv/bin:$work/mac/build/src/third_party/node/mac_arm64/node-darwin-arm64/bin:/opt/homebrew/bin:$PATH"
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
export NINJA_STATUS='[%f/%t %es] '
cd "$work/mac/build/src"
if [[ $# == 0 ]]; then set -- chrome; fi
date
df -h .
caffeinate -i -w $$ &
ninja -C out/Default -k 12 -j "${JOBS:-16}" "$@" &
build=$!
watch_disk() {
    while kill -0 "$build" 2>/dev/null; do
        if (( $(df -k . | awk 'NR==2 {print $4}') < 20 * 1024 * 1024 )); then
            echo 'Stopping build to reserve 20 GiB of free disk space.' >&2
            kill -INT "$build"
            break
        fi
        sleep 30
    done
}
watch_disk &
watcher=$!
trap 'kill "$watcher" 2>/dev/null || true' EXIT
wait "$build"
date
df -h .
