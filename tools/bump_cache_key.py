#!/usr/bin/env python3
"""Increment the Nina worker's IndexedDB compiled-module cache key.

The key is written as either `const CACHE_KEY = "nina-engine-v3-N";` or
`const CACHE_KEY = "nina-engine-v3-" + N;`.  Both spellings must be handled so a
full rebuild cannot fail after spending minutes linking the WASM.
"""
import re
import sys
from pathlib import Path

CONCAT = re.compile(r'(const CACHE_KEY = "nina-engine-v3-")(\s*\+\s*)(\d+)(\s*;)')
QUOTED = re.compile(r'(const CACHE_KEY = "nina-engine-v3-)(\d+)(")')


def bump(text: str) -> str:
    new, count = CONCAT.subn(
        lambda m: m.group(1) + m.group(2) + str(int(m.group(3)) + 1) + m.group(4),
        text, count=1,
    )
    if count:
        return new
    new, count = QUOTED.subn(
        lambda m: m.group(1) + str(int(m.group(2)) + 1) + m.group(3),
        text, count=1,
    )
    if count:
        return new
    raise ValueError("could not find CACHE_KEY in worker source")


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: bump_cache_key.py FILE")
    path = Path(sys.argv[1])
    path.write_text(bump(path.read_text()))


if __name__ == "__main__":
    main()
