"""Submit a one-shot launchd build. Closing a terminal never kills Ninja."""
import os
import plistlib
from pathlib import Path
import subprocess
import sys
import time

root = Path(__file__).resolve().parents[1]
work = root / "target/chromium"
current = work / "build.label"
domain = f"gui/{os.getuid()}"
if current.exists():
    old = current.read_text().strip()
    if not old.startswith("local.blue.build.") or not old.split(".")[-1].isdigit():
        sys.exit("Unexpected build label")
    status = subprocess.run(["launchctl", "list", old], capture_output=True, text=True)
    if status.returncode == 0:
        if '"PID" =' in status.stdout:
            sys.exit(f"Build is still running. See {work}/{old}.log")
        subprocess.run(["launchctl", "bootout", f"{domain}/{old}"], check=True)

label = f"local.blue.build.{time.time_ns()}"
log = str(work / (label + ".log"))
plist = work / (label + ".plist")
program = "chromium-build.sh"
args = sys.argv[1:]
if args[:1] == ["--stead"]:
    program = "stead-build.sh"
    args = args[1:]
plist.write_bytes(plistlib.dumps(dict(
    Label=label,
    ProgramArguments=[str(root / "tools" / program), *args],
    StandardOutPath=log, StandardErrorPath=log, RunAtLoad=True, KeepAlive=False,
    WorkingDirectory=str(root),
)))
subprocess.run(["launchctl", "bootstrap", domain, plist], check=True)
current.write_text(label + "\n")
print(log)
