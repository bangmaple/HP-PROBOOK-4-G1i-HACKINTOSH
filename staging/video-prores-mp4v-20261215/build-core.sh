#!/bin/bash
# build-core.sh: the XeGfx core for this bundle = core-idrfix 6cbf4b1a + patches/03 (AppleJPEGNumCores, the integrated
# core 0c16a33f) + patches/05 (IOAfterburnerProResDecode under NVRAM xegfx-vt-prores). Builds only: no install, no KC, no
# sudo. Never touches ~/hackintosh/src/idrfix/NvGfx-idrfix itself (copies it with cp -Rc).
#   1. copy + patch 03, build: must print 0c16a33f (= video-integrated-20261215/core, the gate)
#   2. + patch 05, build twice: both must print the same sha
#   3. the install-video-system.sh core marker checks + the new key string, then copy to core/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
W=${W:-$HOME/hackintosh/src/video-prores-mp4v/core}
BI=$HOME/hackintosh/usb/arc-xegfx/video/core-idrfix/build-idrfix.sh
INTEGRATED=0c16a33f514b948e6359f26230c139e8693f2b0de50928d313dcb7eae2f95e1f
mkdir -p "$W"
build() { XEGFX_TREE="$1" bash "$BI" | sed -n 's/^idrfix: //p'; }
T="$W/NvGfx-idrfix-prores"
rm -rf "$T"; cp -Rc "$SRC" "$T"
(cd "$T" && patch -p1 < "$HERE/patches/03-xegfx-core-applejpeg-key.patch")
g=$(build "$T"); echo "patch 03 only: $g"
[ "$g" = "$INTEGRATED" ] || { echo "the 03-only copy does not rebuild 0c16a33f: stop" >&2; exit 1; }
(cd "$T" && patch -p1 < "$HERE/patches/05-xegfx-core-afterburner-prores-key.patch")
a=$(build "$T"); b=$(build "$T"); echo "patched: $a / $b"
[ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'power-down request outside system sleep' "$B" && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" && grep -aq 'XeGfx V2: VT nub' "$B" \
  && grep -aq 'AppleJPEGNumCores' "$B" && grep -aq 'IOAfterburnerProResDecode' "$B" || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
codesign -v "$NEW"
rm -rf "$HERE/core/XeGfx.kext"; ditto "$NEW" "$HERE/core/XeGfx.kext"
echo "core/XeGfx.kext: $(shasum -a 256 "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx"
