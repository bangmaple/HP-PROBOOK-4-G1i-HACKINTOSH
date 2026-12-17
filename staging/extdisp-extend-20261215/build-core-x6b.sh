#!/bin/bash
# build-core-x6b.sh: core-x6 + patches/36 (X6b: flip snapshot allocates the LinuxKPI task before its spinlock -- panic 12-16 02:51).  Was build-core-x6.sh: core-x5 + patches/34 (X6: cold hotplug, no external display needed at boot).  Was build-core-x5.sh: core-x4 + patches/32 (X5: zero-copy flips on the extended pipes: growable flip slots, xgX3Flip).
# Was build-core-x3p.sh: merged core + patches/27 (X3p: PLANE_SURF_1_A put back after pipe B commits).
# Was build-core-merged.sh: ONE core = shutdown-fast-x3 tree, X3 rev 2 (c208c250 gate) + patches/22 (X3k
# hotplug, NVRAM xegfx-disp-hotplug) + patches/23 (hdmi-audio-x3 patch 22 rebased + replug ELD, NVRAM xegfx-disp-audio)
# + patches/24 (sleep-audit S2: suspended from the first suspend step) + patches/25 (X3k poll across sleep)
# + shutdown-fast patches/20 (fastclose) applied LAST.
# Builds only; no install, no sudo.  Uses ~/hackintosh/usb/shutdown-fast-x3-20261215/build-core.sh --gate-only to
# reconstruct and hash-gate the base (gates 1-3: 5b1869b3, c208c250, c208c250), then builds twice.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SF=$HOME/hackintosh/usb/shutdown-fast-x3-20261215
W=${W:-$HOME/hackintosh/src/extdisp-extend/x6b-core}
BI3=$HERE/build-idrfix-x6b.sh
X3REV=2 W="$W" bash "$SF/build-core.sh" --gate-only
T="$W/NvGfx-shutdown-x3-rev2"
build() { XEGFX_TREE="$1" bash "$BI3" | sed -n 's/^idrfix: //p'; }
cc_driver() {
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
(cd "$T" && patch -p1 -s < "$HERE/patches/22-xegfx-core-x3k-hotplug.patch" && patch -p1 -s < "$HERE/patches/23-xegfx-core-hdmi-audio-x3-on-x3k.patch" \
   && patch -p1 -s < "$HERE/patches/24-xegfx-core-s2-pm-transition-gate.patch" && patch -p1 -s < "$HERE/patches/25-xegfx-core-x3k-sleep.patch" \
   && patch -p1 -s < "$HERE/patches/27-core-x3p-plane-a-restore.patch" \
   && patch -p1 -s < "$HERE/patches/29-xegfx-core-x4-two-extended.patch" \
   && patch -p1 -s < "$HERE/patches/32-xegfx-core-x5-ext-zero-copy.patch" \
   && patch -p1 -s < "$HERE/patches/34-xegfx-core-x6-cold-hotplug.patch" \
   && patch -p1 -s < "$HERE/patches/36-xegfx-core-x6b-snapshot-current.patch")
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$SF/patches/20-xegfx-core-fastclose.patch")
cc_driver "$T"; a=$(build "$T")
rm -f "$T/gpu/xegfx/out/obj/i915/i915_driver.c.o"; cc_driver "$T"; b=$(build "$T")
echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'power-down request outside system sleep' "$B" && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" \
  && grep -aq 'XeGfx V2: VT nub' "$B" && grep -aq 'AppleJPEGNumCores' "$B" && grep -aq 'IOAfterburnerProResDecode' "$B" \
  && grep -aq 'kms: X2 health' "$B" && grep -aq 'kms: X3 ' "$B" && grep -aq 'falls back to the X1 mirror' "$B" \
  && grep -aq 'xegfx-fastclose' "$B" && grep -aq 'kms: X3k' "$B" && grep -aq 'xegfx-disp-hotplug' "$B" && grep -aq 'xgAudioCodecWake' "$B" && grep -aq 'X3k replug: ELD written' "$B" && grep -aq 'X3k wake: re-checking' "$B" && grep -aq 'kms: X3p ' "$B" && grep -aq 'kms: X4 pipe' "$B" && grep -aq 'fb-index %u' "$B" && grep -aq 'xgX3Flip' "$B" && grep -aq 'X6 cold hotplug' "$B" && otool -tV -p _xg_i915_flip_snapshot "$B" | sed -n 3,60p | grep -q lkpi_current \
  && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && otool -tV -p _i915_driver_postclose "$B" | sed -n 3,80p | grep -q _linux_queue_work_on \
  || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
nm -u "$B" | sort > "$W/undef-x6b.txt"; nm -u "$SF/core/XeGfx.kext/Contents/MacOS/XeGfx" | sort | diff - "$W/undef-x6b.txt" || echo "(undefined-symbol diff vs afac5f62 above)"
codesign -v "$NEW"
rm -rf "$HERE/core-x6b/XeGfx.kext"; mkdir -p "$HERE/core-x6b"; ditto "$NEW" "$HERE/core-x6b/XeGfx.kext"
echo "core-x6b/XeGfx.kext: $(shasum -a 256 "$HERE/core-x6b/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core-x6b/XeGfx.kext/Contents/MacOS/XeGfx"
