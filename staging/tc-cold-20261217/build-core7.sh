#!/bin/bash
# build-core7.sh: XeGfx core7 = installed core6 (7b0a6965 = x6b-core + 44 45 46 49 50 51 52 53, see
# ../boot-logo-20261217) + patches/54 (TC port / TCSS power diagnostics at sleep; opt-in release of leftover TCSS power
# requests on idle Type-C ports).  Builds only: no install, no KC, no sudo, no git.
#   bash build-core7.sh --gate   copy fresh, apply 44..53, rebuild, compare with 7b0a6965
#   bash build-core7.sh          gate, apply 54, build twice, stage core7/XeGfx.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
BL=$HOME/hackintosh/usb/boot-logo-20261217
SRC=$HOME/hackintosh/src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2
T=${T:-$HOME/hackintosh/src/tc-cold/tree}
BI3=$HOME/hackintosh/usb/extdisp-extend-20261215/build-idrfix-x6b.sh
BASE=7b0a69659e5ab8551c3a55d60b25b2395bb66ee4eee2048ef2a56a0ac8c72bda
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
rm -f "$T/gpu/xegfx/out/obj/i915/xg_display_hook.c.o"
cc "$T" gpu/xkpi/src/i915/i915_driver.c
g=$(build "$T") || exit 1; echo "gate (core6 rebuilt): $g"; [ "$g" = "$BASE" ] || { echo "gate failed" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/54-xegfx-core-tc-cold.patch")
cc "$T" gpu/xkpi/src/i915/xg_i915_pm.c; a=$(build "$T") || exit 1
rm -f "$T/gpu/xegfx/out/obj/i915/xg_i915_pm.c.o"; cc "$T" gpu/xkpi/src/i915/xg_i915_pm.c; b=$(build "$T") || exit 1
echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
grep -aq 'use_dsb %d' "$B" && grep -aq 'xegfxtcrel' "$B" && grep -aq 'XEGFX: pm: tc' "$B" || { echo "marker check failed" >&2; exit 1; }
nm -u "$B" | sort > "$HERE/undef-core7.txt"; diff "$BL/undef-core-fastboot6.txt" "$HERE/undef-core7.txt" || echo "(undefined-symbol diff vs 7b0a6965 above)"
codesign -v "$NEW"
rm -rf "$HERE/core7/XeGfx.kext"; mkdir -p "$HERE/core7"; ditto "$NEW" "$HERE/core7/XeGfx.kext"
echo "core7/XeGfx.kext: $(shasum -a 256 "$HERE/core7/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
