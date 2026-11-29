#!/usr/bin/env python3
"""Convert Nina's validated x86 code-unit map into UEWASM function roots.

UEWASM's `uewrecomp` derives function roots mostly from `.pdata` (Unreal
builds).  Nina's VC6-era PE has no useful `.pdata`, but the native port already
has a validated recursive-descent code map:

    ../linuxport/lt_re/data/code_units.txt   ("<hex VA> <length>" per instruction)

This tool reads that map plus the PE, finds direct call targets, and emits the
`functions` array (`[[start_rva, end_rva], ...]`) that UEWASM's `uewlift` job
format expects in each module.

It also reads the native port's `ltdata.bin` + `layout.json` to find data→code
pointers (vtables/callbacks/jump tables).  Their target VAs are merged into the
emitted `functions` ranges: UEWASM resolves indirect calls by exact guest VA,
so every stored code pointer must have a lifted entry.  The original
`(site, target)` pairs are also emitted as `startup_patches`, usable when a
module is relocated away from its original image base.

Usage:
    python3 tools/uewasm_code_units.py \
        --exe ../linuxport/lt_re/lithtechreal.exe \
        --units ../linuxport/lt_re/data/code_units.txt \
        --out spikes/uewasm/engine_functions.json
"""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path

import pefile
from capstone import CS_ARCH_X86, CS_MODE_32, CS_OP_IMM, Cs


def parse_args() -> argparse.Namespace:
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--exe", type=Path, required=True, help="lithtechreal.exe")
    p.add_argument("--units", type=Path, required=True, help="code_units.txt")
    p.add_argument("--out", type=Path, required=True, help="output JSON")
    p.add_argument(
        "--layout",
        type=Path,
        help="layout.json from the native port (default: beside --exe)",
    )
    p.add_argument(
        "--data-image",
        type=Path,
        help="ltdata.bin from the native port (default: beside --exe)",
    )
    p.add_argument(
        "--split-every",
        type=int,
        default=0,
        help="add synthetic roots every N bytes of long chains (0 = none, default)",
    )
    return p.parse_args()


def main() -> None:
    args = parse_args()
    pe = pefile.PE(str(args.exe))
    image_base = pe.OPTIONAL_HEADER.ImageBase

    units: list[tuple[int, int]] = []
    for line in args.units.read_text().splitlines():
        parts = line.split()
        if len(parts) < 2 or parts[0].startswith("#"):
            continue
        units.append((int(parts[0], 16), int(parts[1])))
    unit_starts = {va for va, _ in units}
    unit_end = max(va + size for va, size in units)

    entry = image_base + pe.OPTIONAL_HEADER.AddressOfEntryPoint
    starts: set[int] = {entry}
    # Runtime-discovered callback addresses (from `[trap] call to ...` in the
    # UEWASM shell) can be added without a full static re-analysis.
    extra = os.environ.get("LT_EXTRA_ROOTS", "")
    for token in extra.split(","):
        token = token.strip()
        if not token:
            continue
        va = int(token, 16)
        if va not in unit_starts:
            raise SystemExit(f"LT_EXTRA_ROOTS entry {token} is not a validated instruction start")
        starts.add(va)
    md = Cs(CS_ARCH_X86, CS_MODE_32)
    md.detail = True
    for va, size in units:
        rva = va - image_base
        data = pe.get_data(rva, size)
        if len(data) != size:
            continue
        for ins in md.disasm(data, va):
            # Native lift_all.py emits a label (and therefore a callable root)
            # for every immediate operand that points at a known instruction:
            # direct calls and jumps, jcc targets, callbacks and SEH handlers.
            # Missing jcc targets breaks indirect-call dispatch at run time —
            # e.g. 0x4c3561 is only a `jne` target but is called through a
            # function pointer by the lifted engine.
            for op in ins.operands:
                if op.type == CS_OP_IMM and op.imm in unit_starts:
                    starts.add(op.imm)

    # Native lift_all.py also finds code addresses stored in data and in the
    # non-instruction gaps of .text, then patches them at startup.  UEWASM has
    # no equivalent of that patch table, so record those targets here.
    layout_path = args.layout or args.exe.parent / "layout.json"
    data_image_path = args.data_image or args.exe.parent / "ltdata.bin"
    data_pointer_sites: list[tuple[int, int]] = []
    if layout_path.exists() and data_image_path.exists():
        layout = json.loads(layout_path.read_text())
        data_va = int(layout["data"])
        data = data_image_path.read_bytes()
        for off in range(0, len(data) - 3, 4):
            target = int.from_bytes(data[off : off + 4], "little")
            if target in unit_starts:
                data_pointer_sites.append((data_va + off, target))

    # DLLs have no native ltdata.bin, so scan their PE data sections directly.
    # This catches vtables and callback arrays that the instruction scanner
    # cannot see (server.dll alone has dozens reached only through pointers).
    for section in pe.sections:
        if not section.Name.startswith((b".rdata", b".data")):
            continue
        section_va = image_base + section.VirtualAddress
        data = pe.get_data(section.VirtualAddress, section.Misc_VirtualSize)
        for off in range(0, len(data) - 3, 4):
            target = int.from_bytes(data[off : off + 4], "little")
            if target in unit_starts:
                data_pointer_sites.append((section_va + off, target))

    # Jump tables and callback pointers can also live in uncovered .text gaps.
    text = next(s for s in pe.sections if s.Name.startswith(b".text"))
    text_va = image_base + text.VirtualAddress
    text_bytes = pe.get_data(text.VirtualAddress, text.Misc_VirtualSize)
    covered = bytearray(len(text_bytes))
    for va, size in units:
        begin, end = va - text_va, va + size - text_va
        if 0 <= begin < end <= len(covered):
            covered[begin:end] = b"\x01" * (end - begin)
    for off in range(0, len(text_bytes) - 3, 4):
        if any(covered[off : off + 4]):
            continue
        target = int.from_bytes(text_bytes[off : off + 4], "little")
        if target in unit_starts:
            data_pointer_sites.append((text_va + off, target))

    data_pointers = {target for _, target in data_pointer_sites}
    extra_roots = sorted(data_pointers - starts)
    # UEWASM's rt_fn_table lookup is by exact guest VA. Include pointer targets
    # as roots. End each range at the next root *only while code units remain
    # contiguous*; otherwise stop at the end of this instruction chain. Without
    # that gap check UEWASM linearly decodes data between functions and reports
    # bogus privileged/rare opcodes as unsupported.
    chains: list[list[tuple[int, int]]] = []
    current: list[tuple[int, int]] = []
    for va, size in sorted(units):
        if current and va != current[-1][0] + current[-1][1]:
            chains.append(current)
            current = []
        current.append((va, size))
    if current:
        chains.append(current)
    chain_end = {
        va: chain[-1][0] + chain[-1][1]
        for chain in chains
        for va, _ in chain
    }

    # Real Nina chains are at most ~220 KB and branch/immediate roots already
    # split them into small functions.  Synthetic roots every N bytes
    # were a conservative knob from an earlier build; they multiplied function
    # counts by ~2.3x and inflated the WASM to 425 MB, so they are off by
    # default.  Keep the option for future PE inputs with genuinely huge chains.
    split_roots: set[int] = set()
    if args.split_every > 0:
        for chain in chains:
            first = chain[0][0]
            for va, _ in chain:
                if va != first and (va - first) % args.split_every == 0:
                    split_roots.add(va)

    ordered = sorted(starts | data_pointers | split_roots)
    next_root: dict[int, int | None] = {}
    nxt = None
    for va in reversed(ordered):
        next_root[va] = nxt
        nxt = va
    functions = []
    for start in ordered:
        contig_end = chain_end.get(start)
        candidate = next_root[start]
        if contig_end is None:
            end = candidate if candidate is not None else unit_end + 1
        elif candidate is not None and candidate < contig_end:
            end = candidate
        else:
            end = contig_end
        functions.append([start - image_base, end - image_base])

    # uewrecomp rebases each PE to its linked module base. Emit both the site
    # and the target as RVAs; the recompiler adds the linked base to the target
    # when `startup_patches_are_rva` is set in the job.
    startup_patches = [[site - image_base, target - image_base] for site, target in sorted(set(data_pointer_sites))]
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(
        json.dumps(
            {
                "source_exe": str(args.exe),
                "source_units": str(args.units),
                "image_base": image_base,
                "instruction_units": len(units),
                "branch_and_immediate_roots": len(starts),
                "runtime_extra_roots": len([v for v in os.environ.get("LT_EXTRA_ROOTS", "").split(",") if v.strip()]),
                "function_starts": len(ordered),
                "data_pointer_sites": len(set(data_pointer_sites)),
                "data_code_pointer_targets": len(data_pointers),
                "synthetic_split_roots": len(split_roots - starts - data_pointers),
                "extra_roots": len(extra_roots),
                "functions": functions,
                "extra_roots_rva": [va - image_base for va in extra_roots],
                "startup_patches": startup_patches,
            },
            indent=2,
        )
        + "\n"
    )
    print(
        f"{len(units)} instructions -> {len(starts)} immediate/branch roots + {len(extra_roots)} pointer-only roots "
        f"= {len(ordered)} function starts; {len(set(data_pointer_sites))} patch sites -> {args.out}"
    )


if __name__ == "__main__":
    main()
