#!/bin/bash
# Installs the Stead sidebar adapter into a Chromium 159 source tree.
#
#   chromium/adapter/install.sh <chromium-src>              install (idempotent)
#   chromium/adapter/install.sh <chromium-src> --check      report, change nothing
#   chromium/adapter/install.sh <chromium-src> --uninstall  revert both steps
#
# Three steps, all reversible:
#   1. Copy files/chrome/browser/ui/views/stead/ into the tree (a new
#      directory owned entirely by this adapter; unchanged files keep their timestamps).
#   2. Apply patches/*.patch with `patch -p1` (BrowserView, the layout
#      delegate and frame/BUILD.gn). A patch already applied is skipped.
#   3. Brand the interface text as Stead with brand.py (originals kept in
#      <chromium-src>/.stead-brand/).
#
# Apply after the ungoogled-chromium patches and domain substitution; the
# patch context does not touch substituted strings either way.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
src="${1:-}"
mode="${2:-install}"
if [[ -z "$src" || ! -f "$src/chrome/VERSION" ]]; then
  echo "usage: $0 <chromium-src> [--check|--uninstall]" >&2
  exit 2
fi
src="$(cd "$src" && pwd)"

major="$(sed -n 's/^MAJOR=//p' "$src/chrome/VERSION")"
if [[ "$major" != "159" && "${STEAD_ADAPTER_ANY_VERSION:-0}" != "1" ]]; then
  echo "error: adapter targets Chromium 159, tree is $major" \
       "(set STEAD_ADAPTER_ANY_VERSION=1 to try anyway)" >&2
  exit 1
fi

patch_flags=(-p1 -s -f -d "$src")
if patch --version 2>/dev/null | grep -q GNU; then
  patch_flags+=(--no-backup-if-mismatch)
fi

dest="$src/chrome/browser/ui/views/stead"
patches=("$here"/patches/*.patch)
old_groups="$here/migrations/0018-stead-window-groups.patch"

patch_state() {  # prints applied | clean | conflict
  if patch "${patch_flags[@]}" -R --dry-run < "$1" > /dev/null 2>&1; then
    echo applied
  elif patch "${patch_flags[@]}" -N --dry-run < "$1" > /dev/null 2>&1; then
    echo clean
  else
    echo conflict
  fi
}

files_state() {
  if [[ ! -d "$dest" ]]; then
    echo absent
  elif diff -rq "$here/files/chrome/browser/ui/views/stead" "$dest" \
         > /dev/null 2>&1; then
    echo current
  else
    echo stale
  fi
}

# The previous 0018 also patched BrowserView::Show and session restore.
# Remove those hooks before replacing the adapter that implemented them.
if [[ -f "$dest/stead_window_group.h" && ! -L "$dest" ]]; then
  case "$mode" in
    install|--uninstall)
      case "$(patch_state "$old_groups")" in
        applied) patch "${patch_flags[@]}" -R < "$old_groups" ;;
        conflict)
          echo "error: cannot remove old Stead window groups from $src" >&2
          exit 1
          ;;
      esac
      rm "$dest/stead_window_group.h"
      ;;
  esac
fi

case "$mode" in
  --check)
    echo "files: $(files_state) ($dest)"
    status=0
    for p in "${patches[@]}"; do
      state="$(patch_state "$p")"
      echo "patch: $state $(basename "$p")"
      [[ "$state" == conflict ]] && status=1
    done
    python3 "$here/brand.py" "$src" --check > /dev/null &&
      echo "branding: current" || echo "branding: pending"
    exit "$status"
    ;;

  --uninstall)
    python3 "$here/brand.py" "$src" --uninstall
    for ((i = ${#patches[@]} - 1; i >= 0; i--)); do
      p="${patches[$i]}"
      if [[ "$(patch_state "$p")" == applied ]]; then
        patch "${patch_flags[@]}" -R < "$p"
        echo "reverted $(basename "$p")"
      fi
    done
    rm -rf "$dest"
    echo "removed $dest"
    ;;

  install)
    # Check every patch before changing anything.
    for p in "${patches[@]}"; do
      if [[ "$(patch_state "$p")" == conflict ]]; then
        echo "error: $(basename "$p") does not apply to $src" >&2
        exit 1
      fi
    done
    if [[ -L "$dest" ]]; then
      echo "refusing to replace a linked source directory" >&2
      exit 1
    fi
    mkdir -p "$dest"
    for file in "$here"/files/chrome/browser/ui/views/stead/*; do
      target="$dest/$(basename "$file")"
      if ! cmp -s "$file" "$target"; then
        install -m 644 "$file" "$target"
      fi
    done
    echo "synced adapter sources to $dest"
    for p in "${patches[@]}"; do
      if [[ "$(patch_state "$p")" == applied ]]; then
        echo "already applied $(basename "$p")"
      else
        patch "${patch_flags[@]}" -N < "$p"
        echo "applied $(basename "$p")"
      fi
    done
    python3 "$here/brand.py" "$src"
    ;;

  *)
    echo "unknown mode: $mode" >&2
    exit 2
    ;;
esac
