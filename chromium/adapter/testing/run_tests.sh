#!/bin/bash
# Builds the mock shell and the standalone verifier/ABI test with the system
# toolchain and runs it. Needs no Chromium build.
#
#   chromium/adapter/testing/run_tests.sh [work_dir]
#
# work_dir defaults to a fresh temporary directory. On success it holds
# Frameworks/libstead_shell.dylib, an ad-hoc signed mock usable in a real
# Chromium build (see chromium/adapter/README.md).
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
files="$here/../files"
src="$files/chrome/browser/ui/views/stead"
work="${1:-$(mktemp -d "${TMPDIR:-/tmp}/stead-adapter-test.XXXXXX")}"
mkdir -p "$work/Frameworks" "$work/Empty" "$work/bin"

cxx=(clang++ -std=c++20 -fobjc-arc -Wall -Wextra -Werror -Wno-unused-parameter
     -mmacosx-version-min=12.0 -I "$files")

"${cxx[@]}" -dynamiclib -install_name @rpath/libstead_shell.dylib \
  -fvisibility=hidden -framework AppKit \
  -o "$work/Frameworks/libstead_shell.dylib" "$here/mock_shell.mm"
chmod 644 "$work/Frameworks/libstead_shell.dylib"
codesign --force --sign - "$work/Frameworks/libstead_shell.dylib"

"${cxx[@]}" -framework AppKit -framework Security -framework CoreFoundation \
  -o "$work/bin/verify_test" "$here/verify_test.mm" "$src/stead_shell_verify.mm"

echo "work dir: $work"
"$work/bin/verify_test" "$work"
