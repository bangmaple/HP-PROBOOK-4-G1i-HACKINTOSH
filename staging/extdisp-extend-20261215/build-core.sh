#!/bin/bash
# build-core.sh: XeGfx core for extdisp-extend-20261215 = core 5b1869b3 (extdisp-fix X2) + patches/07-xegfx-core-x3-extend.patch
# (xg_display_hook.c/.h, xg_kext.cpp, xg_i915.h).
# Builds only: no install, no KC, no sudo.  Never touches other agents' trees (copies core-idrfix with cp -Rc).
#   1. copy + patches 03 + 05 (video-prores-mp4v) + 06 (X2): must rebuild 5b1869b3 (the running core: reproducibility gate)
#   2. + patch 07, build twice: both must print the same sha
#   3. marker checks (install-video-system.sh core checks + X2 + X3 strings), stage core/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
VP=$HOME/hackintosh/usb/video-prores-mp4v-20261215/patches
W=${W:-$HOME/hackintosh/src/extdisp-extend/core-build}
BI=$HOME/hackintosh/usb/arc-xegfx/video/core-idrfix/build-idrfix.sh
BI3=$HERE/build-idrfix-x3.sh     # = BI + xg_i915_flip.c (patch 07 changes the scanout GGTT pool size in xg_i915.h)
BASE=5b1869b38346293e213450cc451637faa78e41c41a6f6f97dfa150225680b85c
mkdir -p "$W"
build() { XEGFX_TREE="$1" bash "${2:-$BI}" | sed -n 's/^idrfix: //p'; }
T="$W/NvGfx-extdisp-extend"
rm -rf "$T"; cp -Rc "$SRC" "$T"
(cd "$T" && patch -p1 < "$VP/03-xegfx-core-applejpeg-key.patch" && patch -p1 < "$VP/05-xegfx-core-afterburner-prores-key.patch" \
   && patch -p1 < "$HERE/patches/06-xegfx-core-x2-extdisp-dsb-off.patch")
g=$(build "$T"); echo "patches 03+05+06: $g"
[ "$g" = "$BASE" ] || { echo "the 03+05+06 copy does not rebuild 5b1869b3: stop" >&2; exit 1; }
g3=$(build "$T" "$BI3"); echo "patches 03+05+06, +xg_i915_flip.c recompiled: $g3"
[ "$g3" = "$BASE" ] || { echo "recompiling xg_i915_flip.c alone changes the core: stop" >&2; exit 1; }
[ "${1:-}" = "--gate-only" ] && exit 0
(cd "$T" && patch -p1 < "$HERE/patches/07-xegfx-core-x3-extend.patch")
a=$(build "$T" "$BI3"); b=$(build "$T" "$BI3"); echo "patched: $a / $b"
[ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'power-down request outside system sleep' "$B" && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" && grep -aq 'XeGfx V2: VT nub' "$B" \
  && grep -aq 'AppleJPEGNumCores' "$B" && grep -aq 'IOAfterburnerProResDecode' "$B" && grep -aq 'kms: X2 health' "$B" \
  && grep -aq 'kms: X3 ' "$B" && grep -aq 'xegfx-kms-ext-kapi' "$B" \
  || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
codesign -v "$NEW"
rm -rf "$HERE/core/XeGfx.kext"; mkdir -p "$HERE/core"; ditto "$NEW" "$HERE/core/XeGfx.kext"
echo "core/XeGfx.kext: $(shasum -a 256 "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx"
