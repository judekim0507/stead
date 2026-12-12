#!/bin/bash
# Keep the dylib's final link on the same SDK and linker as Chromium. Apple's
# 27A9269 linker can produce a misaligned Mach-O string pool rejected by dyld.
set -euo pipefail
cd "$(dirname "$0")/.."
linker="$PWD/target/chromium/mac/build/src/third_party/llvm-build/Release+Asserts/bin/ld64.lld"
sdk=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
test -x "$linker"
test -d "$sdk"
SDKROOT="$sdk" cargo rustc --locked --release --lib -- -C "link-arg=-fuse-ld=$linker" -C "link-arg=-Wl,-syslibroot,$sdk" -C link-arg=-Wl,-install_name,@rpath/libstead_shell.dylib
tools/check-shell.sh target/release/libstead_shell.dylib
