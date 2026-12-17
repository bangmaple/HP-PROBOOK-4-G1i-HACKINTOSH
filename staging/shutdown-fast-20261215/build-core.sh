#!/bin/bash
# build-core.sh (shutdown-fast-20261215): XeGfx core = core 216c87ee (idrfix + video patches 03/05, the running core)
# + patches/06-xegfx-fastclose.patch.  Builds only: no install, no KC, no sudo, no git.
#   gate A: fresh copy of the 216c87ee tree, build-idrfix.sh must print 216c87ee
#   gate B: drm-kmod's i915_driver.c moved unmodified into the overlay (gpu/xkpi/src/i915 + exclude.txt): still 216c87ee
#   then patch 06, build twice (fresh compile of the touched files each time): both shas must match
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=${SRC:-$HOME/hackintosh/src/video-prores-mp4v/core/NvGfx-idrfix-prores}   # = core 216c87ee tree
W=${W:-$HOME/hackintosh/src/shutdown-fast}
BI=$HOME/hackintosh/usb/arc-xegfx/video/core-idrfix/build-idrfix.sh
BASE=216c87ee074ca4bbf752a2516d436aeb2c688bf5209a5a0b9476845f83f5317f
UP=$HOME/src/xe-src/drm-kmod/drivers/gpu/drm/i915/i915_driver.c
T="$W/NvGfx-shutdown"
build() { XEGFX_TREE="$1" bash "$BI" | sed -n 's/^idrfix: //p'; }
cc_driver() {  # compile the overlay i915_driver.c exactly like build-idrfix.sh's cc1
  local X=$1/gpu/xegfx
  (cd "$X" && TREE="$1" XEGFX_OVERLAY="$1/gpu/xkpi" SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk \
    python3 - i915 "$1/gpu/xkpi/src/i915/i915_driver.c" <<'PY'
import sys, os
sys.path.insert(0, "harness"); import score
score.OBJ = os.path.abspath("out/obj"); score.ensure_links()
_f = score.flags; score.flags = lambda m: _f(m) + ["-ffile-prefix-map=" + os.environ["TREE"] + "=" + os.environ["HOME"] + "/hackintosh/src/NvGfx-combined"]
r = score.compile_one((sys.argv[1], os.path.abspath(sys.argv[2]))); sys.exit(0 if r[2] else 1)
PY
  ) || { echo "i915_driver.c compile failed" >&2; exit 1; }
}
mkdir -p "$W"; rm -rf "$T"; cp -Rc "$SRC" "$T"
a=$(build "$T"); echo "gate A (copy): $a"; [ "$a" = "$BASE" ] || { echo "gate A failed" >&2; exit 1; }
cp "$UP" "$T/gpu/xkpi/src/i915/i915_driver.c"
printf '%s\n' 'i915_driver.c                 # MIT; replaced by src/i915/ (HP shutdown-fast: postclose leaves freed objects to mm.free_work under xegfx.fastclose)' >> "$T/gpu/xkpi/exclude.txt"
cc_driver "$T"; b=$(build "$T"); echo "gate B (overlay move): $b"; [ "$b" = "$BASE" ] || { echo "gate B failed" >&2; exit 1; }
(cd "$T" && patch -p1 --no-backup-if-mismatch < "$HERE/patches/06-xegfx-fastclose.patch")
cc_driver "$T"; c1=$(build "$T")
rm -f "$T/gpu/xegfx/out/obj/i915/i915_driver.c.o"; cc_driver "$T"; c2=$(build "$T")
echo "patched: $c1 / $c2"; [ "$c1" = "$c2" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
# the install-video-system.sh core markers (as video-prores-mp4v build-core.sh) + the new ones
grep -aq 'power-down request outside system sleep' "$B" && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" && grep -aq 'XeGfx V2: VT nub' "$B" \
  && grep -aq 'AppleJPEGNumCores' "$B" && grep -aq 'IOAfterburnerProResDecode' "$B" \
  && grep -aq 'xegfx-fastclose' "$B" && grep -aq 'xegfx.fastclose' "$B" || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
codesign -v "$NEW"
mkdir -p "$HERE/core"; rm -rf "$HERE/core/XeGfx.kext"; ditto "$NEW" "$HERE/core/XeGfx.kext"
echo "core/XeGfx.kext: $(shasum -a 256 "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx"
