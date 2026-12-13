#!/bin/bash
# Builds the Settings library and opens it with sample state (no Chromium).
set -euo pipefail
cd "$(dirname "$0")/.."
tools/stead-settings.sh
xcrun swiftc -O -swift-version 5 -module-cache-path target/settings/cache \
    tools/settings-preview/main.swift -o target/settings/preview
exec target/settings/preview "$PWD/target/release/libstead_settings.dylib"
