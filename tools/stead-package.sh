#!/bin/bash
# Local arm64 development only. Use --shell-only after rebuilding the Rust
# cdylib to reuse the last signed Chromium framework and its nested helpers.
set -euo pipefail
umask 022
root=$(cd "$(dirname "$0")/.." && pwd -P)
target="$root/target"
mac="$target/chromium/mac"
entitlements="$mac/entitlements"
source_app="$mac/build/src/out/Default/Chromium.app"
dest="$target/Stead.app"
library="$target/release/libstead_shell.dylib"
bundle_id=dev.stead.blue.chromium
product_dir='Stead Blue Development'

fail() { printf 'stead-package: %s\n' "$*" >&2; exit 1; }
read_key() { /usr/bin/plutil -extract "$2" raw "$1"; }
# Sign with a stable identity when there is one: the Keychain then remembers
# "Always Allow" for Stead's Safe Storage key across rebuilds. An ad-hoc
# signature changes with every build, so macOS asks again after each one.
# STEAD_SIGN_IDENTITY=- forces ad hoc.
identity=${STEAD_SIGN_IDENTITY:-$(/usr/bin/security find-identity -v -p codesigning 2>/dev/null |
    /usr/bin/awk '/"Apple Development: / { print $2; exit }')}
identity=${identity:--}
sign() { /usr/bin/codesign --force --sign "$identity" --timestamp=none "$@"; }

mode=full
if [[ $# == 1 && $1 == --shell-only ]]; then
    mode=shell
    source_app="$dest"
elif [[ $# != 0 ]]; then
    fail "usage: tools/stead-package.sh [--shell-only]"
fi

[[ -d "$target" && ! -L "$target" && ! -L "$dest" ]] || fail "expected a local target directory and bundle"
previous=
if [[ -e "$dest" ]]; then
    previous=$(/usr/bin/stat -f %i "$dest")
    old="$dest/Contents/Info.plist"
    [[ $(read_key "$old" CFBundleIdentifier) == "$bundle_id" &&
       $(read_key "$old" CrProductDirName) == "$product_dir" ]] || fail "refusing to replace an unrelated app at $dest"
fi
[[ -x "$source_app/Contents/MacOS/Chromium" ]] || fail "missing Chromium executable in $source_app"
[[ -f "$library" && ! -L "$library" ]] || fail "build the shell with tools/stead-library.sh"
[[ -d "$root/assets" && -z $(find "$root/assets" -type l -print -quit) ]] || fail "expected a local assets tree"
[[ -f "$entitlements/app-entitlements.plist" ]] || fail "missing macOS signing recipe"

# Clone into a private directory on the destination volume. cp -c falls back
# to copying on filesystems without clonefile. Never sign the build output.
stage=$(mktemp -d "$target/.stead-package.XXXXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Stead.app"
contents="$app/Contents"
info="$contents/Info.plist"
framework="$contents/Frameworks/Chromium Framework.framework"
helpers="$framework/Helpers"
shell="$contents/Frameworks/libstead_shell.dylib"
/bin/cp -cR "$source_app" "$app"

# Chromium frameworks use relative symlinks to Versions/Current. Reject
# links back to the build output before changing anything in the clone.
while IFS= read -r -d '' link; do
    [[ $(/bin/realpath "$link") == "$app/"* ]] || fail "external or dangling link: $link"
done < <(find "$app" -type l -print0)
[[ $(read_key "$info" CFBundleIdentifier) == "$bundle_id" &&
   $(read_key "$info" CFBundleExecutable) == Chromium ]] || fail "wrong Chromium build"
[[ -x "$framework/Chromium Framework" && -d "$helpers" ]] || fail "incomplete Chromium framework"
for helper in 'Chromium Helper' 'Chromium Helper (Renderer)' 'Chromium Helper (GPU)' 'Chromium Helper (Alerts)'; do
    [[ -x "$helpers/$helper.app/Contents/MacOS/$helper" ]] || fail "missing $helper"
done
[[ ! -L "$shell" && ! -L "$contents/Resources/Stead" ]] || fail "unexpected shell symlink"
/usr/bin/plutil -replace SteadShell -bool true "$info"
/usr/bin/plutil -replace CFBundleDisplayName -string Stead "$info"
# The menu bar's and Activity Monitor's name. The bundle keeps Chromium's
# file names (the framework and helpers are found by them).
/usr/bin/plutil -replace CFBundleName -string Stead "$info"
/usr/bin/plutil -replace CrProductDirName -string "$product_dir" "$info"

# Match the loader's regular-file and permission checks. Replace the cloned
# asset directory in full so removing an icon also removes it from the app.
rm -rf -- "$contents/Resources/Stead"
/bin/cp -cR "$root/assets" "$contents/Resources/Stead"
# Extensions that ship with Stead, as their authors publish them.
rm -rf -- "$contents/Resources/Extensions"
"$root/tools/stead-extensions.sh" "$contents/Resources/Extensions"
/usr/bin/install -m 755 "$library" "$shell"
/usr/bin/lipo -verify_arch arm64 "$shell"
exports=$(/usr/bin/nm -arch arm64 -gjU "$shell")
for symbol in stead_mount_v1 stead_sync_v1 stead_favicon_v1 stead_unmount_v1; do
    grep -Fxq "_$symbol" <<< "$exports" || fail "missing $symbol in $library"
done
sign --identifier "$bundle_id.shell" "$shell"
/usr/bin/codesign --verify --strict --all-architectures "$shell"

# The native Settings window (SwiftUI). Rebuilt when its sources changed.
settings_library="$target/release/libstead_settings.dylib"
settings="$contents/Frameworks/libstead_settings.dylib"
if [[ ! -f "$settings_library" || -n $(find "$root/settings" -newer "$settings_library" -print -quit) ]]; then
    "$root/tools/stead-settings.sh" > /dev/null
fi
[[ ! -L "$settings" ]] || fail "unexpected settings symlink"
/usr/bin/install -m 755 "$settings_library" "$settings"
exports=$(/usr/bin/nm -arch arm64 -gjU "$settings")
for symbol in stead_settings_show_v1 stead_settings_update_v1 stead_settings_close_v1; do
    grep -Fxq "_$symbol" <<< "$exports" || fail "missing $symbol in $settings_library"
done
sign --identifier "$bundle_id.settings" "$settings"
/usr/bin/codesign --verify --strict --all-architectures "$settings"

# Follow the pinned ungoogled-chromium-macos signing order. Bundle
# identifiers come from the generated plists, including those for Aperitif.
# No Team ID exists for ad-hoc binaries. The release runtime and library
# flags would reject the ad-hoc Chromium framework and shell on dlopen.
# CS_RESTRICT on an ad-hoc process also denies dyld's @executable_path
# expansion for Chromium Framework and libaperitif on macOS 27.
options=kill
if [[ $mode == full ]]; then
    for tool in chrome_crashpad_handler app_mode_loader web_app_shortcut_copier; do
        sign --identifier "$tool" --options "$options" "$helpers/$tool"
    done
    for helper in "$helpers"/*.app; do
        id=$(read_key "$helper/Contents/Info.plist" CFBundleIdentifier)
        case "$helper" in
            *Renderer\).app) kind=renderer ;;
            *GPU\).app) kind=gpu ;;
            *) sign --identifier "$id" --options "$options" "$helper"; continue ;;
        esac
        sign --identifier "$id" --options "$options" \
            --entitlements "$entitlements/helper-$kind-entitlements.plist" "$helper"
    done
    for dylib in "$framework/Libraries/"*.dylib; do
        [[ -f "$dylib" ]] || continue
        sign --identifier "$(basename "$dylib" .dylib)" "$dylib"
    done
    sign --identifier "$(read_key "$framework/Resources/Info.plist" CFBundleIdentifier)" "$framework"
fi
sign --identifier "$bundle_id" --options "$options" \
    --entitlements "$entitlements/app-entitlements.plist" "$app"
/usr/bin/codesign --verify --deep --strict --all-architectures "$app"

# Publish only a verified bundle. On replacement, atomically exchange the
# directories so the previous development copy winds up inside our stage.
/usr/bin/python3 - "$app" "$dest" "$previous" <<'PY'
import ctypes
import os
import sys

new, dest = map(os.fsencode, sys.argv[1:3])
previous = sys.argv[3]
if previous and os.lstat(dest).st_ino != int(previous):
    sys.exit("The output changed while packaging. Leaving it untouched.")
libc = ctypes.CDLL(None, use_errno=True)
# <sys/stdio.h>: RENAME_SWAP for updates, RENAME_EXCL for a first install.
flags = 0x02 if previous else 0x04
if libc.renamex_np(new, dest, flags) != 0:
    error = ctypes.get_errno()
    raise OSError(error, os.strerror(error), dest)
PY
printf 'Packaged %s (signed by %s)\n' "$dest" "$([[ $identity == - ]] && echo ad-hoc || echo "$identity")"
