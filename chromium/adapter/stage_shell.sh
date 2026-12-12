#!/bin/bash
# Puts a shell library into a built Chromium app where --stead-shell looks for
# it: <App>.app/Contents/Frameworks/libstead_shell.dylib.
#
#   chromium/adapter/stage_shell.sh <App.app> <libstead_shell.dylib> [identity]
#
# identity: a codesign identity ("Developer ID Application: …"), or "-" for
# ad-hoc (the default). The loader accepts:
#   - a team-signed app: only a library signed by the same team;
#   - an ad-hoc or unsigned app (local builds): any valid signature, ad-hoc
#     included. Unsigned, modified, symlinked or group/world-writable files
#     are always refused.
#
# Run it BEFORE sign_and_package_app.sh seals the app. Staging into an app
# that is already sealed breaks its signature; re-run the packaging script's
# final app `sign` step afterwards. A plain ninja output (out/*/Chromium.app,
# never packaged) needs no re-signing.
set -euo pipefail

app="${1:-}"
lib="${2:-}"
identity="${3:--}"
if [[ ! -d "$app/Contents" || ! -f "$lib" ]]; then
  echo "usage: $0 <App.app> <libstead_shell.dylib> [codesign identity|-]" >&2
  exit 2
fi

for symbol in _stead_mount_v1 _stead_sync_v1 _stead_unmount_v1; do
  if ! nm -gU "$lib" | grep -q " T $symbol\$"; then
    echo "error: $lib does not export $symbol" >&2
    exit 1
  fi
done

dest="$app/Contents/Frameworks/libstead_shell.dylib"
mkdir -p "$app/Contents/Frameworks"
rm -f "$dest"
cp "$lib" "$dest"
chmod 644 "$dest"

if [[ "$identity" == "-" ]]; then
  codesign --force --sign - --identifier libstead_shell "$dest"
else
  codesign --force --sign "$identity" --timestamp --identifier libstead_shell \
    "$dest"
fi
codesign --verify --strict "$dest"
echo "staged $dest"
codesign -dv "$dest" 2>&1 | grep -E '^(Identifier|TeamIdentifier|Signature)='
