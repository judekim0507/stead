#!/usr/bin/env python3
"""Lists every titled row in the settings pages, for the search index.

Prints `file<TAB>struct<TAB>title<TAB>detail` lines. With --check, lists the
rows on pages (not sheets) that settings/SearchIndex.swift doesn't know, so
search can't find them yet.
"""
import re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent / "settings" / "Pages"
STR = r'"((?:[^"\\]|\\.)*)"'
title_re = re.compile(r'\b(?:title|label):\s*' + STR)
detail_re = re.compile(r'\bdetail:\s*' + STR)
struct_re = re.compile(r'^(?:private |fileprivate )?struct (\w+)')

def rows():
    for path in sorted(root.glob("*.swift")):
        lines = path.read_text().splitlines()
        struct = None
        for i, line in enumerate(lines):
            m = struct_re.match(line)
            if m:
                struct = m.group(1)
            if ".init(title:" in line:  # an alert, not a row
                continue
            for t in title_re.finditer(line):
                title = t.group(1)
                if "\\(" in title:
                    continue
                detail = ""
                window = "\n".join([line[t.end():]] + lines[i + 1:i + 4])
                d = detail_re.search(window)
                if d and not title_re.search(window[:d.start()]):
                    nxt = window[d.end():].lstrip()
                    # A detail that is one branch of a choice is left out.
                    if not nxt.startswith((":", "?", "+")) and "\\(" not in d.group(1):
                        detail = d.group(1)
                yield path.stem, struct, title, detail

def normalized(text):
    return " ".join(re.sub(r"[^0-9a-z]+", " ", text.lower().replace("’", "").replace("'", "")).split())

def check():
    index = (root.parent / "SearchIndex.swift").read_text()
    known = {normalized(t) for t in re.findall(r'(?:e\(\.\w+, |title: )' + STR, index)}
    # Pages are found by their own titles.
    shell = (root.parent / "Shell.swift").read_text()
    known |= {normalized(t) for t in re.findall(r'case \.\w+: ' + STR, shell)}
    missing = []
    for file, struct, title, detail in rows():
        # Only what a page shows; sheets and editors open from a row that is.
        if not struct or not struct.endswith("Page") or struct in ("SiteDetailPage", "OriginPage", "AddStartupPage"):
            continue
        key = normalized(title)
        if key not in known and not any(key.endswith(" " + k) for k in known if len(k) > 3):
            missing.append(f"{file}: {title}")
    for line in missing:
        print(line)
    return 1 if missing else 0

if __name__ == "__main__":
    if sys.argv[1:] == ["--check"]:
        sys.exit(check())
    for file, struct, title, detail in rows():
        print(f"{file}\t{struct}\t{title}\t{detail}")
