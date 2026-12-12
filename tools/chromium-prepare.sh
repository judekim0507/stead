#!/bin/bash
# Prepare one arm64 checkout outside the maintained source tree. The release
# archive avoids a depot_tools mirror and a second copy of Chromium history.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
work="$root/target/chromium"
mkdir -p "$work"
cd "$work"
touch .metadata_never_index
if [[ ! -x venv/bin/python ]]; then
    uv venv --python 3.13 venv
    uv pip install --python venv/bin/python PySocks==1.7.1 httplib2==0.32.1 pyparsing==3.3.3 certifi==2026.11.20
fi
export PATH="$work/venv/bin:$PATH"
lock() { python -c 'import sys,json; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$root/chromium/lock.json" "$1"; }
version=$(lock version)
if [[ ! -d mac ]]; then
    git clone --depth 1 --branch "$version" --recurse-submodules --shallow-submodules \
        https://github.com/ungoogled-software/ungoogled-chromium-macos.git mac
fi
cd mac
uc=$PWD/ungoogled-chromium
src=$PWD/build/src
[[ $(git rev-parse HEAD) == "$(lock macos)" && $(git -C "$uc" rev-parse HEAD) == "$(lock ungoogled)" ]] || {
    echo "Unexpected upstream revision. Use a fresh build directory." >&2
    exit 1
}
export PATCH_BIN=$(command -v gpatch)
export SSL_CERT_FILE=$(python -m certifi)
if [[ ! -f build/source.ok || ! -f build/toolchain.ok ]]; then
    python "$root/tools/chromium-fetch.py"
fi
if [[ ! -f build/source.ok ]]; then
    mkdir -p "$src"
    xz -T8 -dc "build/download_cache/chromium-$version-lite.tar.xz" | tar -xf - --strip-components 1 -C "$src"
    touch build/source.ok
fi
if [[ ! -f build/patches.ok ]]; then
    python "$uc/utils/prune_binaries.py" "$src" "$uc/pruning.list"
    python "$uc/utils/patches.py" apply "$src" "$uc/patches" "$PWD/patches"
    python "$uc/utils/domain_substitution.py" apply -r "$uc/domain_regex.list" -f "$uc/domain_substitution.list" "$src"
    touch build/patches.ok
fi
if [[ ! -f build/toolchain.ok ]]; then
    python retrieve_and_unpack_resource.py -p arm64
    touch build/toolchain.ok
fi
cd "$src"
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
test -f "$SDKROOT/SDKSettings.json"
mkdir -p out/Default/sdk
if [[ $(readlink out/Default/sdk/selected_macos_sdk || true) != "$SDKROOT" ]]; then
    ln -sfn "$SDKROOT" out/Default/sdk/selected_macos_sdk
fi
export PATH="$src/third_party/node/mac_arm64/node-darwin-arm64/bin:$PATH"
if [[ ! -x "$work/node/node_modules/@esbuild/darwin-arm64/bin/esbuild" ]]; then
    "$src/third_party/node/mac_arm64/node-darwin-arm64/bin/npm" install --prefix "$work/node" --ignore-scripts --no-save --package-lock=false \
        --no-audit --no-fund @esbuild/darwin-arm64@0.28.2
fi
python "$root/tools/chromium-configure.py"
if [[ ! -x out/Default/gn ]]; then
    CXX=clang++ ./tools/gn/bootstrap/bootstrap.py -j 12 -o out/Default/gn --skip-generate-buildfiles
fi
if [[ ! -f ../bindgen.ok ]]; then
    ./tools/rust/build_bindgen.py --skip-test
    touch ../bindgen.ok
fi
if [[ ! -f ../crubit.ok ]]; then
    "$work/mac/build_crubit.sh"
    touch ../crubit.ok
fi
./out/Default/gn gen out/Default --fail-on-unused-args
