#!/bin/bash
# Launch Services can return success even when dyld aborts at startup.
# Check only the process owning the isolated development profile.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
profile="$root/target/chromium/profile"
library="$root/target/Stead.app/Contents/Frameworks/libstead_shell.dylib"

ready() {
    local owner pid
    owner=$(readlink "$profile/SingletonLock") || return 1
    pid=${owner##*-}
    [[ $pid =~ ^[1-9][0-9]*$ ]] || return 1
    /usr/sbin/lsof -nP -a -p "$pid" -t "$library" >/dev/null 2>&1 || return 1
    /usr/bin/pgrep -P "$pid" -f -- '--type=renderer' >/dev/null || return 1
    echo "Stead loaded the GPUI library and started a Chromium renderer (PID $pid)."
}

for ((attempt=0; attempt<40; attempt++)); do
    if ready; then exit 0; fi
    sleep 0.5
done
echo "Stead did not load the packaged GPUI library and a renderer within 20 seconds. Check the build log and macOS crash reports." >&2
exit 1
