#!/bin/bash
# build-core.sh (shutdown-fast-x3-20261215): XeGfx core = the INSTALLED core 2edff6a7 (X3 rev 1 = idrfix + 03 + 05 +
# X2 06 + X3 07 rev 1) + the shutdown-fast fastclose change (patches/20, = shutdown-fast-20261215 patch 06 rebased).
# Builds only: no install, no KC, no sudo, no git.  Other agents' trees are only copied (cp -Rc).
#   gate 1: copy of src/idrfix + 03 + 05 + X2 06                    -> 5b1869b3 (extdisp-fix core)
#   gate 2: + patches/07 rev 1 (reconstructed, see README)          -> 2edff6a7 (the installed core, UUID 3771DCB0)
#           (X3REV=2: + extdisp-extend patches/07 rev 2              -> c208c250, staged rev 2 core)
#   gate 3: drm-kmod i915_driver.c moved unmodified into the overlay -> still 2edff6a7
#   then patches/20, build twice (fresh compile of i915_driver.c each time): both shas must match
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
VP=$HOME/hackintosh/usb/video-prores-mp4v-20261215/patches
XP=$HOME/hackintosh/usb/extdisp-extend-20261215/patches
W=${W:-$HOME/hackintosh/src/shutdown-fast-merge/core-build}
BI=$HOME/hackintosh/usb/arc-xegfx/video/core-idrfix/build-idrfix.sh
BI3=$HOME/hackintosh/usb/extdisp-extend-20261215/build-idrfix-x3.sh   # = BI + xg_i915_flip.c (X3 pool size)
UP=$HOME/src/xe-src/drm-kmod/drivers/gpu/drm/i915/i915_driver.c
SHA_X2=5b1869b38346293e213450cc451637faa78e41c41a6f6f97dfa150225680b85c
SHA_X3A=2edff6a7c4260e7f10898f9069e69450ddf56a950aac4a662854488c95a749f8
# X3REV=2 (optional): same merge on top of the STAGED, not installed, X3 rev 2 core c208c250 (extdisp-extend patches/07,
# rev 2 = rev 1 + 30 s mirror fallback watchdog) -> core-rev2/.  Default (X3REV=1): the installed rev 1 -> core/.
X3REV=${X3REV:-1}
if [ "$X3REV" = 2 ]; then P07="$XP/07-xegfx-core-x3-extend.patch"; SHA_X3A=c208c2504d28f6d201f69ec71f32cf4acf001f5589cf1036aa1256cc94341e06; OUT=core-rev2
else P07="$HERE/patches/07-xegfx-core-x3-extend-rev1.patch"; OUT=core; fi
T="$W/NvGfx-shutdown-x3-rev$X3REV"
build() { XEGFX_TREE="$1" bash "${2:-$BI3}" | sed -n 's/^idrfix: //p'; }
cc_driver() {  # compile the overlay i915_driver.c exactly like build-idrfix.sh's cc1 (same flags, same object name)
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
(cd "$HERE/patches" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "patch checksums changed" >&2; exit 1; }
mkdir -p "$W"; rm -rf "$T"; cp -Rc "$SRC" "$T"
(cd "$T" && patch -p1 -s < "$VP/03-xegfx-core-applejpeg-key.patch" && patch -p1 -s < "$VP/05-xegfx-core-afterburner-prores-key.patch" \
   && patch -p1 -s < "$XP/06-xegfx-core-x2-extdisp-dsb-off.patch")
g1=$(build "$T" "$BI"); echo "gate 1 (03+05+X2 06): $g1"; [ "$g1" = "$SHA_X2" ] || { echo "gate 1 failed" >&2; exit 1; }
(cd "$T" && patch -p1 -s < "$P07")
g2=$(build "$T"); echo "gate 2 (+07 rev $X3REV): $g2"; [ "$g2" = "$SHA_X3A" ] || { echo "gate 2 failed" >&2; exit 1; }
cp "$UP" "$T/gpu/xkpi/src/i915/i915_driver.c"
printf '%s\n' 'i915_driver.c                 # MIT; replaced by src/i915/ (HP shutdown-fast: postclose leaves freed objects to mm.free_work under xegfx.fastclose)' >> "$T/gpu/xkpi/exclude.txt"
cc_driver "$T"; g3=$(build "$T"); echo "gate 3 (overlay move): $g3"; [ "$g3" = "$SHA_X3A" ] || { echo "gate 3 failed" >&2; exit 1; }
[ "${1:-}" = "--gate-only" ] && exit 0
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/20-xegfx-core-fastclose.patch")
cc_driver "$T"; c1=$(build "$T")
rm -f "$T/gpu/xegfx/out/obj/i915/i915_driver.c.o"; cc_driver "$T"; c2=$(build "$T")
echo "patched: $c1 / $c2"; [ "$c1" = "$c2" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
# install-video-system.sh core markers + X2/X3 + fastclose strings; postclose must reach the tunable + queue_work
grep -aq 'power-down request outside system sleep' "$B" && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" && grep -aq 'XeGfx V2: VT nub' "$B" \
  && grep -aq 'AppleJPEGNumCores' "$B" && grep -aq 'IOAfterburnerProResDecode' "$B" && grep -aq 'kms: X2 health' "$B" \
  && grep -aq 'kms: X3 ' "$B" && grep -aq 'xegfx-kms-ext-kapi' "$B" \
  && grep -aq 'xegfx-fastclose' "$B" && grep -aq 'xegfx.fastclose' "$B" \
  && otool -tV -p _i915_driver_postclose "$B" | sed -n 3,80p | grep -q _linux_queue_work_on \
  || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
codesign -v "$NEW"
mkdir -p "$HERE/$OUT"; rm -rf "$HERE/$OUT/XeGfx.kext"; ditto "$NEW" "$HERE/$OUT/XeGfx.kext"
echo "$OUT/XeGfx.kext: $(shasum -a 256 "$HERE/$OUT/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/$OUT/XeGfx.kext/Contents/MacOS/XeGfx"
