#!/bin/bash
# build-core-fastboot.sh: XeGfx core-s0ix45 (e5148648, installed) + patches/46 (xegfxfastboot: keep the boot image
# on the panel at the K2 takeover) -> core-fastboot/XeGfx.kext.  Builds only: no install, no KC, no sudo, no git.
# Tree: ~/hackintosh/src/boot-logo/tree = cp -Rc of ~/hackintosh/src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2
# + patches 44 + 45 (exactly what usb/xegfx-s0ix-20261216/build-core-s0ix.sh does).  Gate: that must relink to e5148648.
#   bash build-core-fastboot.sh --gate   copy fresh, 44+45, rebuild, compare with e5148648
#   bash build-core-fastboot.sh          gate, apply 46, build twice, stage core-fastboot/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2
T=${T:-$HOME/hackintosh/src/boot-logo/tree}
BI3=$HOME/hackintosh/usb/extdisp-extend-20261215/build-idrfix-x6b.sh
BASE=e5148648d3d401750b54deba0580d15528b2f5e6e7b6bd1e03043298fb57d3e6
build() { local s; s=$(XEGFX_TREE="$1" bash "$BI3" | sed -n 's/^idrfix: //p'); [[ "$s" =~ ^[0-9a-f]{64}$ ]] || { echo "build/link failed: $s" >&2; exit 1; }; echo "$s"; }
cc_driver() {  # as build-core-s0ix.sh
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
for p in 44-xegfx-core-s0ix-pci-d3 45-xegfx-core-s0ix-audio-pw2; do
  (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/$p.patch"); done
cc_driver "$T"; g=$(build "$T") || exit 1; echo "gate (core-s0ix45 rebuilt): $g"; [ "$g" = "$BASE" ] || { echo "gate failed" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/46-xegfx-core-fastboot.patch")
OUTD=core-fastboot
if [ "${STOP46:-}" != 1 ]; then  # 49: vblank on for the inherited pipe + 100 ms vblank check + 150 ms commit limit
  (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/49-xegfx-core-fastboot-vblank.patch"); OUTD=core-fastboot2
  if [ "${STOP49:-}" != 1 ]; then  # 50: pipe DE IRQ enables, 2-interrupt check, nonblocking fastset with a real 150 ms bound
    (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/50-xegfx-core-fastboot-irq-bounded.patch"); OUTD=core-fastboot3
    if [ "${STOP50:-}" != 1 ]; then  # 51: 150 ms bound from the queued commit, timing + hw_done diagnostics
      (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/51-xegfx-core-fastboot-bound-after-queue.patch"); OUTD=core-fastboot4
      if [ "${STOP51:-}" != 1 ]; then  # 52: no color_mgmt_changed; queued commit_work run inline after 20 ms
        (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/52-xegfx-core-fastboot-inline-tail.patch"); OUTD=core-fastboot5
        if [ "${STOP52:-}" != 1 ]; then  # 53: enable_dsb off for the fastboot commit (event otherwise only from the DSB irq)
          (cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/53-xegfx-core-fastboot-no-dsb.patch"); OUTD=core-fastboot6; fi; fi; fi; fi; fi
rm -f "$T/gpu/xegfx/out/obj/i915/xg_display_hook.c.o"
cc_driver "$T"; a=$(build "$T") || exit 1
rm -f "$T/gpu/xegfx/out/obj/i915/i915_driver.c.o" "$T/gpu/xegfx/out/obj/i915/xg_display_hook.c.o"; cc_driver "$T"; b=$(build "$T") || exit 1
echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'xegfxpcipm=3' "$B" && grep -aq 'kms: fastboot' "$B" && { [ "$OUTD" = core-fastboot ] || grep -aq 'fastboot vblank on' "$B"; } && { [ "$OUTD" = core-fastboot ] || [ "$OUTD" = core-fastboot2 ] || grep -aq 'flip_done in %llu us' "$B"; } && { [ "$OUTD" != core-fastboot4 ] || grep -aq 'fastboot timing' "$B"; } && { [ "$OUTD" != core-fastboot5 ] || grep -aq 'tail run inline' "$B"; } && { [ "$OUTD" != core-fastboot6 ] || grep -aq 'use_dsb %d' "$B"; } && grep -aq 'xegfxfastboot' "$B" || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
nm -u "$B" | sort > "$HERE/undef-$OUTD.txt"
diff "$HOME/hackintosh/usb/xegfx-s0ix-20261216/undef-core-s0ix45.txt" "$HERE/undef-$OUTD.txt" || echo "(undefined-symbol diff vs e5148648 above)"
codesign -v "$NEW"
rm -rf "$HERE/$OUTD/XeGfx.kext"; mkdir -p "$HERE/$OUTD"; ditto "$NEW" "$HERE/$OUTD/XeGfx.kext"
echo "$OUTD/XeGfx.kext: $(shasum -a 256 "$HERE/$OUTD/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
