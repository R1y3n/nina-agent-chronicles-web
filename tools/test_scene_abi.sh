#!/bin/sh
# Guard against using the rewritten Linux port's shifted SceneDesc layout in
# the browser HLE.  The web port runs the original PE engine, whose SceneDesc
# is the 0xec-byte shipped ABI from nolfsrc ltworld.h.
set -eu
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
HLE="$ROOT/vendor/UEWASM/runtime/hle_nina.c"

# Scene raw dumps use snprintf(); WebGL2 builds compile this file as C99+.
grep -qF '#include <stdio.h>' "$HLE"
grep -qF '(uint32_t)LD32(scene + base + i)' "$HLE"
# Dumps must also be periodic: one-shot traces scroll away before the user can
# copy a console log after clicking New Game.
grep -qF 'nr_scene_calls <= 2 || nr_scene_calls % 6000u == 0' "$HLE"
grep -qF '[ren] state #' "$HLE"

grep -qF 'viewport 0xa4, FOV 0xb4/0xb8, far 0xbc, camera 0xc0' "$HLE"
grep -qF 'rotation 0xcc, object list 0xdc/0xe0' "$HLE"
grep -qF 'int l = (int)(LD32(scene + 0xa4u) & 0x7fffffffu);' "$HLE"
grep -qF 'nr_cam[0] = nr_f32(scene + 0xc0u);' "$HLE"
grep -qF 'float near_z = 7.0f, far_z = nr_f32(scene + 0xbcu);' "$HLE"
grep -qF 'nr_f32(scene + 0xb4u) * 0.5f' "$HLE"
grep -qF 'uint32_t objs = LD32(scene + 0xdcu), nobj = LD32(scene + 0xe0u);' "$HLE"

# Shipped LTObject layout: position 0x18c, radius 0x1a4, world BSP 0x1a8.
grep -qF 'nr_ldvec(p, obj + 0x18cu);' "$HLE"
grep -qF 'nr_f32(obj + 0x1a4u)' "$HLE"
grep -qF 'LD32(obj + 0x1a8u)' "$HLE"

# Linux/Talon port offsets must not creep back into the shipped-engine HLE.
if grep -qF 'LD32(scene + 0xbcu) & 0x7fffffffu' "$HLE"; then
    echo 'wrong port SceneDesc viewport offset 0xbc' >&2
    exit 1
fi
if grep -qF 'nr_f32(scene + 0xd8u)' "$HLE"; then
    echo 'wrong port SceneDesc camera offset 0xd8' >&2
    exit 1
fi
if grep -qF 'nr_f32(scene + 0xd4u)' "$HLE"; then
    echo 'wrong port SceneDesc far offset 0xd4' >&2
    exit 1
fi
if grep -qF 'LD32(scene + 0xf4u), nobj = LD32(scene + 0xf8u)' "$HLE"; then
    echo 'wrong port SceneDesc object-list offsets 0xf4/0xf8' >&2
    exit 1
fi

echo SCENE_ABI_TEST_OK
