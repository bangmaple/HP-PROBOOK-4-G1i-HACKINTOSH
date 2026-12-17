#!/bin/bash
# build-core9.sh: XeGfx core9 = installed core7 (fd237f57 = x6b-core + 44 45 46 49..53 + tc-cold 54)
#   + patches/55 (sleep-deep-review RC6: s2idle keeps GT RC6, opt-in xegfxs2idlerc6=1, rc6 log; = their core8 5a2e48a9)
#   + patches/56 (sleep-blank B3: backlight dark via KAPI -3; used by XeGfxDisplay 0.7.5, xegfxslpblank=0 off).
# Replaces both "core8" builds (5a2e48a9 RC6-only, 5394b283 backlight-only).  Builds only: no install, no KC, no sudo, no git.
#   bash build-core9.sh --gate   copy fresh, 44..54 -> must be fd237f57, + 55 -> must be 5a2e48a9
#   bash build-core9.sh          gates, + 56, build twice, stage core9/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BL=$HOME/hackintosh/usb/boot-logo-20261217
TC=$HOME/hackintosh/usb/tc-cold-20261217
SRC=$HOME/hackintosh/src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2
T=${T:-$HOME/hackintosh/src/sleep-blank/tree9}
BI3=$HOME/hackintosh/usb/extdisp-extend-20261215/build-idrfix-x6b.sh
CORE7=fd237f578c3edf01ceccc639417d4c61b60b9c013eb80a8474b465c2506ee841
RC6=5a2e48a931a91036d8015c38cdb929349e3fca251e6bd653907cca49cd074d80
build() { local s; s=$(XEGFX_TREE="$1" bash "$BI3" | sed -n 's/^idrfix: //p'); [[ "$s" =~ ^[0-9a-f]{64}$ ]] || { echo "build/link failed: $s" >&2; exit 1; }; echo "$s"; }
cc() {  # $1 tree, $2 module-relative source: score.py's flags, objects named as the original build names them
  (cd "$1/gpu/xegfx" && TREE="$1" XEGFX_OVERLAY="$1/gpu/xkpi" SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk \
    python3 - i915 "$1/$2" <<'PY'
import sys, os
sys.path.insert(0, "harness"); import score
score.OBJ = os.path.abspath("out/obj"); score.ensure_links()
_f = score.flags; score.flags = lambda m: _f(m) + ["-ffile-prefix-map=" + os.environ["TREE"] + "=" + os.environ["HOME"] + "/hackintosh/src/NvGfx-combined"]
r = score.compile_one((sys.argv[1], os.path.abspath(sys.argv[2]))); sys.exit(0 if r[2] else 1)
PY
  ) || { echo "$2 compile failed" >&2; exit 1; }
}
rm -rf "$T"; mkdir -p "$(dirname "$T")"; cp -Rc "$SRC" "$T"
for p in 44-xegfx-core-s0ix-pci-d3 45-xegfx-core-s0ix-audio-pw2 46-xegfx-core-fastboot 49-xegfx-core-fastboot-vblank \
         50-xegfx-core-fastboot-irq-bounded 51-xegfx-core-fastboot-bound-after-queue 52-xegfx-core-fastboot-inline-tail \
         53-xegfx-core-fastboot-no-dsb; do
  (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$BL/patches/$p.patch"); done
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$TC/patches/54-xegfx-core-tc-cold.patch")
rm -f "$T/gpu/xegfx/out/obj/i915/xg_display_hook.c.o"
cc "$T" gpu/xkpi/src/i915/i915_driver.c
cc "$T" gpu/xkpi/src/i915/xg_i915_pm.c
g=$(build "$T") || exit 1; echo "gate 1 (core7): $g"; [ "$g" = "$CORE7" ] || { echo "gate 1 failed" >&2; exit 1; }
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/55-xegfx-core-s2idle-rc6.patch")
cc "$T" gpu/xkpi/src/i915/intel_gt_pm.c   # overlay: same object name as drm-kmod's (out/obj/i915/intel_gt_pm.c.o)
cc "$T" gpu/xkpi/src/i915/xg_i915_pm.c
g=$(build "$T") || exit 1; echo "gate 2 (RC6 core8): $g"; [ "$g" = "$RC6" ] || { echo "gate 2 failed" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/56-xegfx-core-backlight-dark.patch")
a=$(build "$T") || exit 1
rm -f "$T"/gpu/xegfx/out/obj/i915/{xg_display_hook,xg_i915_pm,intel_gt_pm}.c.o
cc "$T" gpu/xkpi/src/i915/intel_gt_pm.c; cc "$T" gpu/xkpi/src/i915/xg_i915_pm.c; b=$(build "$T") || exit 1
echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'xegfxs2idlerc6' "$B" && grep -aq 'XEGFX: pm: rc6 suspend' "$B" && grep -aq 'XEGFX: pm: tc' "$B" && grep -aq 'B3 backlight dark' "$B" \
  && grep -aq 'use_dsb %d' "$B" || { echo "marker check failed" >&2; exit 1; }
nm -u "$B" | sort > "$HERE/undef-core9.txt"; diff "$TC/undef-core7.txt" "$HERE/undef-core9.txt" || echo "(undefined-symbol diff vs fd237f57 above)"
codesign -v "$NEW"
rm -rf "$HERE/core9/XeGfx.kext"; mkdir -p "$HERE/core9"; ditto "$NEW" "$HERE/core9/XeGfx.kext"
echo "core9/XeGfx.kext: $(shasum -a 256 "$HERE/core9/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
