"""Configure the pinned macOS recipes for a local arm64 development build."""
from pathlib import Path
import json

work = Path(__file__).resolve().parents[1] / "target/chromium"
mac = work / "mac"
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
args.update(enable_precompiled_headers="false", mac_sdk_path='"//out/Default/sdk/selected_macos_sdk"', target_cpu='"arm64"', symbol_level="0", v8_symbol_level="0",
            chrome_pgo_phase="0", use_thin_lto="false", is_official_build="false")
out = src / "out/Default/args.gn"
content = "".join(f"{key} = {value}\n" for key, value in sorted(args.items()))
if not out.exists() or out.read_text() != content:
    out.write_text(content)
