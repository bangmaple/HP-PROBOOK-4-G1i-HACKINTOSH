#!/bin/bash
# build-core.sh: the integrated XeGfx core = core-idrfix 6cbf4b1a + patches/03-xegfx-core-applejpeg-key.patch.
# Builds only (no install, no KC, no sudo). Never touches ~/hackintosh/src/idrfix/NvGfx-idrfix itself.
#   1. cp -Rc NvGfx-idrfix -> $W/NvGfx-idrfix-unmod, build with core-idrfix/build-idrfix.sh: must print 6cbf4b1a (gate)
#   2. cp -Rc NvGfx-idrfix -> $W/NvGfx-idrfix-jpeg, apply the patch, build twice: both must print the same sha
#   3. the install-video-system.sh core marker checks on the result, copy to core/XeGfx.kext
# Expected: 0c16a33f514b948e6359f26230c139e8693f2b0de50928d313dcb7eae2f95e1f (LC_UUID 92AAC3DA-EB75-3788-A05E-F4FC09B6CE63)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
W=${W:-$HOME/hackintosh/src/video-integrated}
BI=$HOME/hackintosh/usb/arc-xegfx/video/core-idrfix/build-idrfix.sh
IDRFIX=6cbf4b1aa5af01a0f06c1abf6ccaeb408330abdd2df92b98a1ab45a430258741
mkdir -p "$W"
build() { XEGFX_TREE="$1" bash "$BI" | sed -n 's/^idrfix: //p'; }
rm -rf "$W/NvGfx-idrfix-unmod"; cp -Rc "$SRC" "$W/NvGfx-idrfix-unmod"
u=$(build "$W/NvGfx-idrfix-unmod"); echo "unmodified copy: $u"
[ "$u" = "$IDRFIX" ] || { echo "unmodified copy does not rebuild 6cbf4b1a: stop" >&2; exit 1; }
rm -rf "$W/NvGfx-idrfix-jpeg"; cp -Rc "$SRC" "$W/NvGfx-idrfix-jpeg"
(cd "$W/NvGfx-idrfix-jpeg" && patch -p1 < "$HERE/patches/03-xegfx-core-applejpeg-key.patch")
a=$(build "$W/NvGfx-idrfix-jpeg"); b=$(build "$W/NvGfx-idrfix-jpeg"); echo "patched: $a / $b"
[ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$W/NvGfx-idrfix-jpeg/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'power-down request outside system sleep' "$B" && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" && grep -aq 'XeGfx V2: VT nub' "$B" \
  && grep -aq 'AppleJPEGNumCores' "$B" || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
codesign -v "$NEW"
rm -rf "$HERE/core/XeGfx.kext"; ditto "$NEW" "$HERE/core/XeGfx.kext"
echo "core/XeGfx.kext: $(shasum -a 256 "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx"
