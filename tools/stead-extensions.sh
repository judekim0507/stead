#!/usr/bin/env bash
# Stages the extensions Stead ships (chromium/extensions/extensions.tsv) into
# a directory, as Chromium's bundled-extensions loader reads it: each crx
# beside an <id>.json naming it and its version.
#
#   tools/stead-extensions.sh <dir>
#
# Downloads are cached in target/extensions and checked against the pinned
# SHA-256 before use.
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd -P)
list="$root/chromium/extensions/extensions.tsv"
cache="$root/target/extensions"
fail() { printf 'stead-extensions: %s\n' "$*" >&2; exit 1; }

[[ $# == 1 ]] || fail "usage: tools/stead-extensions.sh <dir>"
out=$1
mkdir -p "$cache" "$out"

while IFS=$'\t' read -r id version sha url about; do
    [[ -z $id || $id == \#* ]] && continue
    [[ $id =~ ^[a-p]{32}$ && $version =~ ^[0-9.]+$ && $sha =~ ^[0-9a-f]{64}$ ]] ||
        fail "bad entry for $id"
    crx="$cache/$id-$version.crx"
    if [[ ! -f $crx ]] || [[ $(shasum -a 256 "$crx" | cut -d' ' -f1) != "$sha" ]]; then
        tmp=$(mktemp "$cache/.download.XXXXXXXX")
        curl -fsSL --retry 3 -o "$tmp" "$url" || { rm -f "$tmp"; fail "could not download $url"; }
        got=$(shasum -a 256 "$tmp" | cut -d' ' -f1)
        [[ $got == "$sha" ]] || { rm -f "$tmp"; fail "$id: expected $sha, got $got"; }
        mv "$tmp" "$crx"
    fi
    install -m 644 "$crx" "$out/$id.crx"
    printf '{\n  "external_crx": "%s.crx",\n  "external_version": "%s"\n}\n' \
        "$id" "$version" > "$out/$id.json"
    printf 'stead-extensions: %s %s (%s)\n' "$id" "$version" "${about%%,*}"
done < "$list"
