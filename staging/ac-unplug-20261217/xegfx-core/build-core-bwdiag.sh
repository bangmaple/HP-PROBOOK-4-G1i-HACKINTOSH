#!/bin/bash
# build-core-bwdiag.sh: installed core-s0ix45 (e5148648 = core-x6b b46429e3 + s0ix patches 44 + 45)
# + patches/46 (read-only "bw:" lines appended to debug.xegfx_disp: SAGV/QGV/pmdemand/underrun state) -> core-bwdiag.
# Builds only: no install, no KC, no sudo, no git.  Same tool chain and hash gates as
# ~/hackintosh/usb/xegfx-s0ix-20261216/build-core-s0ix.sh, but in this agent's own tree.
#   bash build-core-bwdiag.sh --gate   copy fresh, gate b46429e3, apply 44+45, gate e5148648 (installed), stop
#   bash build-core-bwdiag.sh          the same, then apply 46, build twice (must match), stage core-bwdiag/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2
KIT=$HOME/hackintosh/usb/xegfx-s0ix-20261216
T=${T:-$HOME/hackintosh/src/ac-unplug-20261217/xegfx-core/tree}
BI3=$HOME/hackintosh/usb/extdisp-extend-20261215/build-idrfix-x6b.sh
BASE=b46429e3e5eb97328129393120aad692ca201b7228929eb9f5fa8eed2cf7385f
INST=e5148648d3d401750b54deba0580d15528b2f5e6e7b6bd1e03043298fb57d3e6
build() { local s; s=$(XEGFX_TREE="$1" bash "$BI3" | sed -n 's/^idrfix: //p'); [[ "$s" =~ ^[0-9a-f]{64}$ ]] || { echo "build/link failed: $s" >&2; exit 1; }; echo "$s"; }
cc_driver() {  # as build-core-x6b.sh / build-core-s0ix.sh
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
case "$T" in "$HOME"/hackintosh/src/ac-unplug-20261217/*) ;; *) echo "T must be under src/ac-unplug-20261217" >&2; exit 1;; esac
rm -rf "$T"; mkdir -p "$(dirname "$T")"; cp -Rc "$SRC" "$T"
cc_driver "$T"; g=$(build "$T"); echo "gate 1 (unmodified core-x6b): $g"; [ "$g" = "$BASE" ] || { echo "gate 1 failed" >&2; exit 1; }
for p in 44-xegfx-core-s0ix-pci-d3 45-xegfx-core-s0ix-audio-pw2; do (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$KIT/patches/$p.patch"); done
cc_driver "$T"; g=$(build "$T"); echo "gate 2 (44+45 = installed core-s0ix45): $g"; [ "$g" = "$INST" ] || { echo "gate 2 failed" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/46-xegfx-core-bwdiag.patch")
cc_driver "$T"; a=$(build "$T")
rm -f "$T/gpu/xegfx/out/obj/i915/xg_display_hook.c.o" "$T/gpu/xegfx/out/obj/i915/i915_driver.c.o"; cc_driver "$T"; b=$(build "$T")
echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'xegfxpcipm=3' "$B" && grep -aq 'X6 cold hotplug' "$B" && grep -aq 'xegfx-fastclose' "$B" \
  && grep -aq 'bw: sagv status' "$B" && grep -aq 'bw: pipe %c underrun' "$B" || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
nm -u "$B" | sort > "$HERE/undef-core-bwdiag.txt"
diff "$KIT/undef-core-s0ix45.txt" "$HERE/undef-core-bwdiag.txt" && echo "nm -u: identical to installed e5148648" || echo "(undefined-symbol diff vs e5148648 above)"
codesign -v "$NEW"
rm -rf "$HERE/core-bwdiag/XeGfx.kext"; mkdir -p "$HERE/core-bwdiag"; ditto "$NEW" "$HERE/core-bwdiag/XeGfx.kext"
echo "core-bwdiag/XeGfx.kext: $(shasum -a 256 "$HERE/core-bwdiag/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core-bwdiag/XeGfx.kext/Contents/MacOS/XeGfx"
