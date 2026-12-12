"""Cache and verify the pinned macOS ARM64 archives before extracting them."""
import configparser
import concurrent.futures
import hashlib
import json
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[1]
MAC = ROOT / 'target/chromium/mac'
CACHE = MAC / 'build/download_cache'
LOCK = json.loads((ROOT / 'chromium/lock.json').read_text())

def download(item):
    key, url, filename, algorithm, digest = item
    path = CACHE / filename
    part = path.with_name(filename + '.part')
    if not path.exists():
        print('Fetching', key, flush=True)
        subprocess.run(['curl', '-fLsS', '--retry', '5', '-C', '-', '-o', part, url], check=True)
    source = path if path.exists() else part
    with source.open('rb') as f:
        if hashlib.file_digest(f, algorithm).hexdigest() != digest:
            raise RuntimeError(f'Invalid {algorithm} for {source}')
    if source == part:
        part.rename(path)
    print('Verified', filename, flush=True)

if __name__ == '__main__':
    CACHE.mkdir(parents=True, exist_ok=True)
    config = configparser.ConfigParser()
    config.read(MAC / 'downloads-arm64.ini')
    name = f'chromium-{LOCK["version"]}-lite.tar.xz'
    jobs = [('chromium', f'https://commondatastorage.googleapis.com/chromium-browser-official/{name}',
             name, 'sha256', LOCK['chromium_sha256'])]
    for key in config.sections():
        entry = config[key]
        algorithm = 'sha512' if 'sha512' in entry else 'sha256'
        jobs.append((key, entry['url'], entry['download_filename'], algorithm,
                     entry[algorithm] if algorithm in entry else LOCK[key + '_sha256']))
    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        list(pool.map(download, jobs))
