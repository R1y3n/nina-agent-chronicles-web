#!/bin/sh
# Check that uewrecomp refresh binds decorated mss32 imports and wsock32
# ordinals to runtime HLEs, and writes the right stdcall pops.  No browser or
# full recompile needed.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
UEW="$ROOT/vendor/UEWASM"
BIN="$UEW/rustlift/target/release/uewrecomp"
WORK=$(mktemp -d /tmp/opencode/nina-hle-refresh.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
mkdir -p "$WORK/gen" "$WORK/runtime"
cp "$ROOT/spikes/uewasm/fixtures/hle_refresh_meta.c" "$WORK/gen/meta.c"
cp "$UEW/runtime/hle_nina.c" "$UEW/runtime/hle_net.c" "$WORK/runtime/"

"$BIN" refresh "$WORK/gen" "$WORK/runtime" "$UEW/assets/stdcall32.json"

python3 - "$WORK/gen/meta.c" <<'PY'
import re, sys
from pathlib import Path
s = Path(sys.argv[1]).read_text()
expected = [
    '{hle_DirectInputCreateA, "DirectInputCreateA", "dinput.dll", T_DirectInputCreateA},',
    '{hle_lstrcpyA, "lstrcpyA", "kernel32.dll", T_lstrcpyA},',
    '{hle_OpenFile, "OpenFile", "kernel32.dll", T_OpenFile},',
    '{hle_AIL_startup, "_AIL_startup@0", "mss32.dll", T_AIL_startup},',
    '{hle_AIL_waveOutOpen, "_AIL_waveOutOpen@16", "mss32.dll", T_AIL_waveOutOpen},',
    '{hle_AIL_resume_sample, "_AIL_resume_sample@4", "mss32.dll", T_AIL_resume_sample},',
    '{hle_AIL_set_sample_ms_position, "_AIL_set_sample_ms_position@8", "mss32.dll", T_AIL_set_sample_ms_position},',
    '{hle_AIL_start_3D_sample, "_AIL_start_3D_sample@4", "mss32.dll", T_AIL_start_3D_sample},',
    '{hle_AIL_set_3D_sample_offset, "_AIL_set_3D_sample_offset@8", "mss32.dll", T_AIL_set_3D_sample_offset},',
    '{hle_AIL_resume_3D_sample, "_AIL_resume_3D_sample@4", "mss32.dll", T_AIL_resume_3D_sample},',
    '{hle_AIL_start_stream, "_AIL_start_stream@4", "mss32.dll", T_AIL_start_stream},',
    '{hle_AIL_set_stream_ms_position, "_AIL_set_stream_ms_position@8", "mss32.dll", T_AIL_set_stream_ms_position},',
    '{hle_AIL_pause_stream, "_AIL_pause_stream@8", "mss32.dll", T_AIL_pause_stream},',
    '{hle_AIL_3D_sample_status, "_AIL_3D_sample_status@4", "mss32.dll", T_AIL_3D_sample_status},',
    '{hle_AIL_ms_count, "_AIL_ms_count@0", "mss32.dll", T_AIL_ms_count},',
    '{hle_bind, "#2", "wsock32.dll", T_bind},',
    '{hle_WSAStartup, "#115", "wsock32.dll", T_WSAStartup},',
    '{hle___WSAFDIsSet, "#151", "wsock32.dll", T___WSAFDIsSet},',
]
for line in expected:
    assert line in s, f'missing binding: {line}'
assert '{NULL, "UnknownThing", "x.dll", NULL},' in s, 'unknown import must stay unresolved'

entries = re.findall(r'^\s*\{\w+, "([^"]+)", "[^"]*", \w+\},$', s, re.M)
pops = [int(x) for x in re.search(r'rt_thunk_pops\[\] = \{([^}]*)\};', s).group(1).split(',') if x.strip()]
assert len(pops) == len(entries), (len(pops), len(entries))
at = {name: i for i, name in enumerate(entries)}
for name, want in [('DirectInputCreateA', 16), ('lstrcpyA', 8), ('OpenFile', 12),
                   ('_AIL_startup@0', 0), ('_AIL_waveOutOpen@16', 16),
                   ('_AIL_resume_sample@4', 4), ('_AIL_set_sample_ms_position@8', 8),
                   ('_AIL_start_3D_sample@4', 4), ('_AIL_set_3D_sample_offset@8', 8),
                   ('_AIL_resume_3D_sample@4', 4), ('_AIL_start_stream@4', 4),
                   ('_AIL_set_stream_ms_position@8', 8), ('_AIL_pause_stream@8', 8),
                   ('_AIL_3D_sample_status@4', 4), ('_AIL_ms_count@0', 0),
                   ('#2', 12), ('#115', 8), ('#151', 8)]:
    assert pops[at[name]] == want, f'{name}: pops {pops[at[name]]}, expected {want}'
print('HLE_REFRESH_FIXTURE_OK')
PY

echo HLE_REFRESH_TEST_OK
