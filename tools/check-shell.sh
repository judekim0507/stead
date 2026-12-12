#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
clang -fobjc-arc -framework Cocoa -Ichromium/adapter/files tools/check-shell.m -o target/check-shell
target/check-shell "${1:-target/debug/libstead_shell.dylib}"
