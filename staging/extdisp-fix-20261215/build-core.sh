#!/bin/bash
# build-core.sh: XeGfx core for extdisp-fix-20261215 = core 216c87ee (core-idrfix 6cbf4b1a + patches 03 + 05 from
# video-prores-mp4v-20261215) + patches/06-xegfx-core-x2-extdisp-dsb-off.patch.  Builds only: no install, no KC, no sudo.
# Never touches ~/hackintosh/src/idrfix/NvGfx-idrfix itself (copies it with cp -Rc).
#   1. copy + patches 03 + 05, build: must print 216c87ee (the running core: reproducibility gate)
#   2. + patch 06, build twice: both must print the same sha
#   3. the install-video-system.sh core marker checks + the X2 strings, then copy to core/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
VP=$HOME/hackintosh/usb/video-prores-mp4v-20261215/patches
W=${W:-$HOME/hackintosh/src/extdisp-fix/build}
BI=$HOME/hackintosh/usb/arc-xegfx/video/core-idrfix/build-idrfix.sh
BASE=216c87ee074ca4bbf752a2516d436aeb2c688bf5209a5a0b9476845f83f5317f
mkdir -p "$W"
build() { XEGFX_TREE="$1" bash "$BI" | sed -n 's/^idrfix: //p'; }
T="$W/NvGfx-extdisp-fix"
rm -rf "$T"; cp -Rc "$SRC" "$T"
(cd "$T" && patch -p1 < "$VP/03-xegfx-core-applejpeg-key.patch" && patch -p1 < "$VP/05-xegfx-core-afterburner-prores-key.patch")
g=$(build "$T"); echo "patches 03+05: $g"
[ "$g" = "$BASE" ] || { echo "the 03+05 copy does not rebuild 216c87ee: stop" >&2; exit 1; }
(cd "$T" && patch -p1 < "$HERE/patches/06-xegfx-core-x2-extdisp-dsb-off.patch")
a=$(build "$T"); b=$(build "$T"); echo "patched: $a / $b"
[ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'power-down request outside system sleep' "$B" && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" && grep -aq 'XeGfx V2: VT nub' "$B" \
  && grep -aq 'AppleJPEGNumCores' "$B" && grep -aq 'IOAfterburnerProResDecode' "$B" && grep -aq 'kms: X2 health' "$B" \
  || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
codesign -v "$NEW"
rm -rf "$HERE/core/XeGfx.kext"; mkdir -p "$HERE/core"; ditto "$NEW" "$HERE/core/XeGfx.kext"
echo "core/XeGfx.kext: $(shasum -a 256 "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx"
