"""Configure the pinned macOS recipes for an arm64 build.

STEAD_BUILD=dev (the default) builds quickly for daily work: no official build,
ThinLTO or PGO, and DCHECKs on. STEAD_BUILD=release keeps the recipes' official
build with ThinLTO, Chrome's and V8's PGO profiles, and DCHECKs off, as Chrome
ships. Both share out/Default, so switching rebuilds everything.
"""
from pathlib import Path
import hashlib
import json
import os
import shutil
import subprocess

root = Path(__file__).resolve().parents[1]
work = root / "target/chromium"
mac = work / "mac"
lock = json.loads((root / "chromium/lock.json").read_text())
mode = os.environ.get("STEAD_BUILD", "dev")
if mode not in ("dev", "release"):
    raise SystemExit(f"STEAD_BUILD must be dev or release, not {mode}")
src = mac / "build/src"
devtools = src / "third_party/devtools-frontend/src"
esbuild = work / "node/node_modules/@esbuild/darwin-arm64/bin/esbuild"
tsc = src / "third_party/node/node_modules/typescript/bin/tsc"


def replace(path, before, after):
    data = path.read_text()
    if after in data:
        return
    if data.count(before) != 1:
        raise ValueError(f"Unexpected patch context in {path}")
    path.write_text(data.replace(before, after))


for path in ("scripts/build/ninja/bundle.gni", "scripts/devtools_paths.py"):
    replace(devtools / path, "/opt/homebrew/bin/esbuild", str(esbuild))
replace(devtools / "scripts/build/esbuild.js",
        "'/',\n    'opt',\n    'homebrew',\n    'bin',", json.dumps(str(esbuild.parent)) + ",")
for path in ("scripts/build/typescript/typescript_vars.gni", "third_party/typescript/typescript.py"):
    replace(devtools / path, "/opt/homebrew/bin/tsc", str(tsc))

# Keep the development app distinct from installed Chromium distributions.
replace(src / "chrome/app/theme/chromium/BRANDING",
        "io.ungoogled-software.ungoogled-chromium", "dev.stead.blue.chromium")

keychain = src / "components/os_crypt/common/keychain_password_mac.mm"
replace(keychain, '"Chromium Safe Storage"', '"Stead Blue Development Safe Storage"')
replace(keychain, 'kDefaultAccountName[] = "Chromium";',
        'kDefaultAccountName[] = "Stead Blue Development";')

args = {}
for file in (mac / "ungoogled-chromium/flags.gn", mac / "flags.macos.gn"):
    for line in file.read_text().splitlines():
        if line.strip() and not line.startswith("#"):
            key, value = line.split("=", 1)
            args[key.strip()] = value.strip()
args.update(enable_precompiled_headers="false", mac_sdk_path='"//out/Default/sdk/selected_macos_sdk"', target_cpu='"arm64"')
if mode == "dev":
    args.update(symbol_level="0", v8_symbol_level="0", chrome_pgo_phase="0", use_thin_lto="false",
                is_official_build="false")
else:
    if args.get("is_official_build") != "true" or args.get("chrome_pgo_phase") != "2" or args.get("use_thin_lto") != "true":
        raise SystemExit("The pinned recipes no longer ask for an official ThinLTO PGO build")
    args.update(dcheck_always_on="false")


def sha256(path):
    with path.open("rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def provide(target, url, digest):
    """Put a pinned file at target, from the download cache, verified."""
    if target.exists() and sha256(target) == digest:
        return
    cache = mac / "build/download_cache" / target.name
    if not cache.exists() or sha256(cache) != digest:
        cache.parent.mkdir(parents=True, exist_ok=True)
        part = cache.with_name(cache.name + ".part")
        print("Fetching", target.name, flush=True)
        subprocess.run(["curl", "-fLsS", "--retry", "5", "-o", part, url], check=True)
        if sha256(part) != digest:
            part.unlink()
            raise SystemExit(f"Invalid sha256 for {url}")
        part.replace(cache)
    target.parent.mkdir(parents=True, exist_ok=True)
    staged = target.with_name(target.name + ".part")
    shutil.copyfile(cache, staged)
    staged.replace(target)


if mode == "release":
    pgo = lock["chrome_pgo"]
    if (src / "chrome/build/mac-arm.pgo.txt").read_text().strip() != pgo["name"]:
        raise SystemExit("chrome/build/mac-arm.pgo.txt names a different profile than chromium/lock.json")
    provide(src / "chrome/build/pgo_profiles" / pgo["name"],
            "https://storage.googleapis.com/chromium-optimization-profiles/pgo_profiles/" + pgo["name"],
            pgo["sha256"])
    v8 = lock["v8_builtins_pgo"]
    provide(src / "v8/tools/builtins-pgo/profiles/x64.profile",
            f"https://storage.googleapis.com/chromium-v8-builtins-pgo/by-version/{v8['version']}/x64.profile",
            v8["sha256"])
print(f"Configuring a {mode} build", flush=True)
out = src / "out/Default/args.gn"
content = "".join(f"{key} = {value}\n" for key, value in sorted(args.items()))
if not out.exists() or out.read_text() != content:
    out.write_text(content)
