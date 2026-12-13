#!/usr/bin/env python3
# Copyright 2026 The Stead Authors
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at https://mozilla.org/MPL/2.0/.
"""Brands Chromium's interface text as Stead.

    brand.py <chromium-src>              rewrite (idempotent)
    brand.py <chromium-src> --check      list what would change
    brand.py <chromium-src> --uninstall  restore the originals

Only the text of <message> elements in the string resources changes, so
names, ids and build files stay Chromium's. Credit stays where it is due:
"made possible by the Chromium open source project" keeps its link text,
and ChromiumOS, "Chromium OS" and "the Chromium project" are left alone.
The copyright and company lines become The Stead Authors.

Changed messages get new grit ids, so other locales show these strings in
English until they are translated. Originals are kept beside the tree in
.stead-brand/ for --uninstall.
"""

import pathlib
import re
import shutil
import sys

NAME = "Stead"

# String resources a Chromium build shows; Google Chrome's, Android's and
# test resources are not built here.
ROOTS = ("chrome/app", "components")
SKIP = re.compile(r"google_chrome|android|policy_templates|_test|examples")

MESSAGE = re.compile(r"(<message\b[^>]*>)(.*?)(</message>)", re.S)
# "Chromium" as the product, not the project or the OS.
WORD = re.compile(
    r"\bChromium\b"
    r"(?!<ph name=\"END_LINK_CHROMIUM\")"
    r"(?! open source)(?! project)(?! Project)(?! OS\b)(?! Authors)"
)
AUTHORS = re.compile(r"\bThe Chromium Authors\b")


def brand(text):
    def message(match):
        head, body, tail = match.groups()
        body = AUTHORS.sub(f"The {NAME} Authors", body)
        return head + WORD.sub(NAME, body) + tail

    return MESSAGE.sub(message, text)


def resources(src):
    for root in ROOTS:
        for path in sorted((src / root).rglob("*.grd*")):
            if path.suffix in (".grd", ".grdp") and not SKIP.search(path.name):
                yield path


def main(argv):
    if len(argv) < 2 or not (pathlib.Path(argv[1]) / "chrome/VERSION").is_file():
        print(__doc__.strip().splitlines()[2], file=sys.stderr)
        return 2
    src = pathlib.Path(argv[1]).resolve()
    mode = argv[2] if len(argv) > 2 else "install"
    backup = src / ".stead-brand"

    if mode == "--uninstall":
        for saved in sorted(backup.rglob("*")) if backup.is_dir() else []:
            if saved.is_file():
                shutil.copy2(saved, src / saved.relative_to(backup))
        shutil.rmtree(backup, ignore_errors=True)
        print("restored Chromium's strings")
        return 0

    changed = 0
    for path in resources(src):
        rel = path.relative_to(src)
        original = backup / rel
        # Always brand from the original, so a rerun changes nothing.
        text = (original if original.is_file() else path).read_text(encoding="utf-8")
        branded = brand(text)
        if branded == path.read_text(encoding="utf-8"):
            continue
        changed += 1
        if mode == "--check":
            print(f"would brand {rel}")
            continue
        if not original.is_file():
            original.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, original)
        path.write_text(branded, encoding="utf-8")
        print(f"branded {rel}")
    if mode != "--check":
        print(f"branding: {changed} file(s) changed")
    return 1 if mode == "--check" and changed else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
