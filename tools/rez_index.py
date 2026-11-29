#!/usr/bin/env python3
"""Parse a LithTech REZ v1 file and emit a normalized path index.

This is the nina_web-owned reference parser for the browser VFS spike. It reads
only headers and directory blocks; resource payloads are not copied or emitted.

Usage:
    python3 tools/rez_index.py --rez ../nina_linux_runtest/LOCALE.REZ \
        --out spikes/rez/LOCALE.index.json
"""
from __future__ import annotations

import argparse
import json
import struct
from pathlib import Path


def u32(data: bytes, off: int) -> int:
    return struct.unpack_from("<I", data, off)[0]


def cstr(data: bytes, off: int, end: int) -> tuple[str, int]:
    nul = data.find(b"\0", off, end)
    if nul < 0:
        raise ValueError(f"unterminated string at {off}")
    return data[off:nul].decode("cp1252"), nul + 1


def norm_component(s: str) -> str:
    return s.replace("\\", "/").split("/")[-1].upper()


def norm_path(s: str) -> str:
    s = s.replace("\\", "/")
    if len(s) >= 2 and s[1] == ":":
        s = s[2:]
    return "/".join(p for p in s.split("/") if p and p != ".").upper()


def ext_from_type(raw: bytes) -> str:
    # On-disk REZTYPE is reversed and NUL-padded: b"LLD\0" means "DLL".
    chars = [chr(b) for b in raw[:4] if b]
    return "".join(reversed(chars))


def parse_header(data: bytes) -> dict:
    if len(data) < 168:
        raise ValueError("file is shorter than a REZ header")
    if data[0] != 0x0D or data[1] != 0x0A:
        raise ValueError("bad first CR/LF framing")
    if data[62] != 0x0D or data[63] != 0x0A:
        raise ValueError("bad second CR/LF framing")
    if data[124] != 0x0D or data[125] != 0x0A:
        raise ValueError("bad third CR/LF framing")
    if data[126] != 0x1A:
        raise ValueError(f"unsupported REZ framing byte 0x{data[126]:02x}")
    version = u32(data, 127)
    if version != 1:
        raise ValueError(f"unsupported REZ version {version}")
    names = (
        "root_pos", "root_size", "root_time", "next_write", "time",
        "largest_key_array", "largest_dir_name", "largest_res_name",
        "largest_comment",
    )
    header = {name: u32(data, 131 + 4 * i) for i, name in enumerate(names)}
    header["version"] = version
    header["sorted"] = data[167]
    return header


def parse_index(data: bytes) -> tuple[dict, dict[str, dict], int]:
    header = parse_header(data)
    stack: list[tuple[int, int, tuple[str, ...]]] = [
        (header["root_pos"], header["root_size"], ())
    ]
    seen: set[int] = set()
    items: dict[str, dict] = {}
    directory_blocks = 0

    while stack:
        pos, size, prefix = stack.pop()
        if pos in seen:
            continue
        seen.add(pos)
        directory_blocks += 1
        end = pos + size
        if end > len(data):
            raise ValueError(f"directory block {pos}..{end} is outside the file")
        i = pos
        while i < end:
            if i + 16 > end:
                raise ValueError(f"truncated entry header at {i}")
            etype, epos, esize, etime = struct.unpack_from("<IIII", data, i)
            i += 16
            if etype == 1:
                name, i = cstr(data, i, end)
                stack.append((epos, esize, prefix + (norm_component(name),)))
                continue
            if i + 12 > end:
                raise ValueError(f"truncated resource header at {i}")
            rid = u32(data, i)
            ext = ext_from_type(data[i + 4 : i + 8])
            key_count = u32(data, i + 8)
            i += 12
            name, i = cstr(data, i, end)
            _, i = cstr(data, i, end)  # description
            if i + 4 * key_count > end:
                raise ValueError(f"bad key array at {i}")
            i += 4 * key_count
            leaf = norm_component(name)
            if ext:
                leaf += "." + ext.upper()
            key = "/".join(prefix + (leaf,))
            if key not in items:
                items[key] = {
                    "id": rid,
                    "pos": epos,
                    "size": esize,
                    "time": etime,
                    "ext": ext,
                }
    return header, items, directory_blocks


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--rez", type=Path, required=True)
    ap.add_argument("--out", type=Path, required=True)
    ap.add_argument("--list", action="store_true", help="print every indexed path")
    a = ap.parse_args()

    data = a.rez.read_bytes()
    header, items, directory_blocks = parse_index(data)
    out = {
        "source": str(a.rez.resolve()),
        "file_size": len(data),
        "header": header,
        "directory_blocks": directory_blocks,
        "resources": len(items),
        "items": items,
    }
    a.out.parent.mkdir(parents=True, exist_ok=True)
    a.out.write_text(json.dumps(out, indent=2, sort_keys=True) + "\n")
    print(
        f"{a.rez}: {directory_blocks} directory blocks, {len(items)} resources "
        f"-> {a.out}"
    )
    if a.list:
        for key in sorted(items):
            print(key)


if __name__ == "__main__":
    main()
