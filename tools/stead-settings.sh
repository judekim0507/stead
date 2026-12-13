#!/bin/bash
# Builds Stead's Settings window (settings/*.swift) as libstead_settings.dylib.
# Chromium loads it from Contents/Frameworks when Settings is opened.
set -euo pipefail
cd "$(dirname "$0")/.."
out=target/release/libstead_settings.dylib
mkdir -p target/release target/settings
xcrun swiftc -emit-library -O -parse-as-library -swift-version 5 \
    -module-name SteadSettings -target arm64-apple-macos14.0 \
    -module-cache-path target/settings/cache \
    -Xlinker -install_name -Xlinker @rpath/libstead_settings.dylib \
    $(find settings -name "*.swift" | sort) -o "$out"
for symbol in stead_settings_show_v1 stead_settings_update_v1 stead_settings_close_v1; do
    /usr/bin/nm -gjU "$out" | grep -Fxq "_$symbol" || { echo "stead-settings: missing $symbol" >&2; exit 1; }
done
if ! missing=$(python3 tools/settings-index.py --check); then
    echo "stead-settings: search can't find these yet; add them to settings/SearchIndex.swift:" >&2
    echo "$missing" | sed 's/^/  /' >&2
fi
echo "Built $out"
