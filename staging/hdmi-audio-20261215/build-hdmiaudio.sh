#!/bin/bash
# Build the HDMI-audio core variant. Builds only: no install, no KC, no sudo, no git.
# Tree: ~/hackintosh/src/hdmi-audio/NvGfx-hdmiaudio = a plain copy (cp -Rc, .git link removed) of the worktree
# ~/hackintosh/src/NvGfx-gt1fix at hp-gt1fix2 43cc777, including its out/obj (the state that links to 743c6aac).
# Recompiles the sources gt1fix2 changed plus the HDMI-audio files. --repro was run on the unmodified copy first and
# printed 743c6aac (README); after the A1/A2 edits the same command no longer applies.
#   bash build-hdmiaudio.sh --repro   compile the gt1fix2 sources only, link: must print 743c6aac... (reproducibility gate)
#   bash build-hdmiaudio.sh           same list on the modified tree (xg_display_hook.c, xg_i915_pm.c; xg_kext.cpp
#                                     is compiled by link.sh), link, print the sha
set -euo pipefail
TREE=${XEGFX_TREE:-$HOME/hackintosh/src/hdmi-audio/NvGfx-hdmiaudio}
X=$TREE/gpu/xegfx
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk   # the objects carry this SDK version
export XEGFX_OVERLAY=$TREE/gpu/xkpi
[ -d "$X/out/obj" ] || { echo "no $X/out/obj"; exit 1; }
[ ! -e "$TREE/.git" ] || { echo "$TREE has a .git link: refusing (it would share another worktree's git state)"; exit 1; }
FW=$(mktemp -d); trap 'rm -rf "$FW"' EXIT
cp ~/src/xe-src/fw/LICENSE.i915 ~/src/xe-src/fw/mtl_guc_70.bin \
   ~/src/xe-src/linux-firmware/i915/mtl_huc_gsc.bin ~/src/xe-src/linux-firmware/i915/mtl_gsc_1.bin "$FW/"
cc1() {  # harness/score.py's own flags and output name (out/obj/<mod>/<basename>.o); $1 = module, $2 = source
  (cd "$X" && TREE="$TREE" python3 - "$1" "$2" <<'PY'
import sys, os
sys.path.insert(0, "harness"); import score
score.OBJ = os.path.abspath("out/obj"); score.ensure_links()
# __FILE__ strings as if built in NvGfx-combined (as build-gt1fix2.sh does), so unchanged sources give identical objects
_f = score.flags; score.flags = lambda m: _f(m) + ["-ffile-prefix-map=" + os.environ["TREE"] + "=" + os.environ["HOME"] + "/hackintosh/src/NvGfx-combined"]
r = score.compile_one((sys.argv[1], os.path.abspath(sys.argv[2]))); print(r); sys.exit(0 if r[2] else 1)
PY
  )
}
link() { (cd "$X" && bash tools/link.sh > "$X/out/link-last.txt" 2>&1) || { tail -30 "$X/out/link-last.txt"; echo "link failed"; exit 1; }
         shasum -a 256 "$X/out/XeGfx.kext/Contents/MacOS/XeGfx" | awk '{print $1}'; }
cc1 i915 "$TREE/gpu/xkpi/src/i915/intel_guc_ct.c"
cc1 i915 "$TREE/gpu/xkpi/src/i915/intel_gt.c"
cc1 i915 "$TREE/gpu/xkpi/src/i915/i915_gem_pages.c"
cc1 lkpi "$TREE/gpu/xkpi/src/lkpi/linux_page.c"
cc1 lkpi "$TREE/gpu/xkpi/src/lkpi/linux_idr.c"
cc1 shim "$X/shim/src/fbsd/xg_vm.c"
cc1 shim "$X/shim/src/fbsd/xg_misc.c"
cc1 i915 "$TREE/gpu/xkpi/src/i915/xg_display_hook.c"
cc1 i915 "$TREE/gpu/xkpi/src/i915/xg_i915_pm.c"
if [ "${1:-}" = "--repro" ]; then
  echo "repro: $(XEGFX_FW=$FW link)   (expect 743c6aac... with unmodified sources)"; exit 0
fi
echo "hdmiaudio: $(XEGFX_FW=$FW link)"
echo "out: $X/out/XeGfx.kext"
