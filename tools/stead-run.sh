#!/bin/bash
# Pass additional Chromium flags or URLs after the script name.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd -P)
app="$root/target/Stead.app"
profile="$root/target/chromium/profile"
info="$app/Contents/Info.plist"
shell="$app/Contents/Frameworks/libstead_shell.dylib"

fail() { printf 'stead-run: %s\n' "$*" >&2; exit 1; }
[[ -d "$app" && ! -L "$app" && -x "$app/Contents/MacOS/Chromium" && -f "$shell" && ! -L "$shell" &&
   $(/usr/bin/plutil -extract CFBundleIdentifier raw "$info") == dev.stead.blue.chromium &&
   $(/usr/bin/plutil -extract CrProductDirName raw "$info") == 'Stead Blue Development' ]] ||
    fail "run tools/stead-package.sh first"
for arg in "$@"; do
    case "$arg" in
        -user-data-dir|--user-data-dir|-user-data-dir=*|--user-data-dir=*)
            fail "the development profile cannot be overridden" ;;
    esac
done
[[ ! -L "$root/target" && ! -L "$root/target/chromium" && ! -L "$profile" ]] ||
    fail "expected a local development profile"
mkdir -p -m 700 "$profile"
exec /usr/bin/open -na "$app" --args --stead-shell --user-data-dir="$profile" \
    --no-default-browser-check --no-first-run "$@"
