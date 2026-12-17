#!/bin/bash
# build-core-s0ix.sh: XeGfx core-x6b (b46429e3) + patches/44 (S0ix: 00:02.0 D3hot through IOPCIFamily, PMCSR/DC readback)
# + patches/45 (xegfxpcipm=3: A1 audio wakeref / PW_2 released for system sleep) -> core-s0ix45.  STOP44=1: 44 only -> core-s0ix (37fa7684).
# Builds only: no install, no KC, no sudo, no git.
# Tree: ~/hackintosh/src/xegfx-s0ix/tree = cp -Rc of ~/hackintosh/src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2
# (the tree build-core-x6b.sh left behind; it links to b46429e3).  Gate: the unmodified copy must relink to b46429e3.
#   bash build-core-s0ix.sh --gate   copy fresh, rebuild unmodified, compare with b46429e3
#   bash build-core-s0ix.sh          copy fresh, gate, apply patch 44, build twice, stage core-s0ix/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2
T=${T:-$HOME/hackintosh/src/xegfx-s0ix/tree}
BI3=$HOME/hackintosh/usb/extdisp-extend-20261215/build-idrfix-x6b.sh
BASE=b46429e3e5eb97328129393120aad692ca201b7228929eb9f5fa8eed2cf7385f
build() { local s; s=$(XEGFX_TREE="$1" bash "$BI3" | sed -n 's/^idrfix: //p'); [[ "$s" =~ ^[0-9a-f]{64}$ ]] || { echo "build/link failed: $s" >&2; exit 1; }; echo "$s"; }
cc_driver() {  # as build-core-x6b.sh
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
rm -rf "$T"; mkdir -p "$(dirname "$T")"; cp -Rc "$SRC" "$T"
cc_driver "$T"; g=$(build "$T") || exit 1; echo "gate (unmodified copy): $g"; [ "$g" = "$BASE" ] || { echo "gate failed" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/44-xegfx-core-s0ix-pci-d3.patch")
if [ "${STOP44:-}" = 1 ]; then OUTD=core-s0ix; else
  (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/45-xegfx-core-s0ix-audio-pw2.patch"); OUTD=core-s0ix45; fi
cc_driver "$T"; a=$(build "$T") || exit 1
rm -f "$T/gpu/xegfx/out/obj/i915/i915_driver.c.o" "$T/gpu/xegfx/out/obj/i915/xg_i915_pm.c.o" "$T/gpu/xegfx/out/obj/i915/xg_display_hook.c.o"; cc_driver "$T"; b=$(build "$T") || exit 1
echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'power-down request outside system sleep' "$B" && grep -aq 'xegfx-fastclose' "$B" && grep -aq 'X6 cold hotplug' "$B" \
  && grep -aq 'xegfxpcipm' "$B" && grep -aq 'pmcsr 0x' "$B" && { [ "$OUTD" = core-s0ix ] || grep -aq 'xegfxpcipm=3' "$B"; } \
  && otool -tV -p _xg_i915_flip_snapshot "$B" | sed -n 3,60p | grep -q lkpi_current \
  || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
nm -u "$B" | sort > "$HERE/undef-$OUTD.txt"; nm -u "$SRC/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" | sort | diff - "$HERE/undef-$OUTD.txt" || echo "(undefined-symbol diff vs b46429e3 above)"
codesign -v "$NEW"
rm -rf "$HERE/$OUTD/XeGfx.kext"; mkdir -p "$HERE/$OUTD"; ditto "$NEW" "$HERE/$OUTD/XeGfx.kext"
echo "$OUTD/XeGfx.kext: $(shasum -a 256 "$HERE/$OUTD/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/$OUTD/XeGfx.kext/Contents/MacOS/XeGfx"
