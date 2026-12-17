#!/bin/bash
# build-core.sh (hdmi-audio-x3-20261215): XeGfx core = the INSTALLED core afac5f62 (shutdown-fast-x3: X3 rev 1 2edff6a7
# + patch 20 fastclose) with patches/22 (HDMI audio for the X3 extended display) applied BEFORE patch 20, which stays
# LAST.  Builds only: no install, no KC, no sudo, no git.  Other agents' trees are only copied (cp -Rc).
#   gate 1: copy of src/idrfix + video 03 + 05 + X2 06                -> 5b1869b3
#   gate 2: + shutdown-fast-x3 patches/07 rev 1                        -> 2edff6a7
#   gate 3: drm-kmod i915_driver.c moved unmodified into the overlay   -> 2edff6a7
#   gate 4: + patch 20 (fastclose)                                     -> afac5f62 (the installed core), then 20 reverted
#   then patches/22, then patch 20 LAST; built twice (xg_display_hook.c.o, i915_driver.c.o, xg_kext.cpp.o deleted before each): same sha
#   --prep: stop after gate 4 and leave the tree at gate 3 + 22 not applied (for editing patch 22)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SF=$HOME/hackintosh/usb/shutdown-fast-x3-20261215
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
VP=$HOME/hackintosh/usb/video-prores-mp4v-20261215/patches
XP=$HOME/hackintosh/usb/extdisp-extend-20261215/patches
W=${W:-$HOME/hackintosh/src/hdmi-audio-x3/core-build}
BI=$HOME/hackintosh/usb/arc-xegfx/video/core-idrfix/build-idrfix.sh
BI3=$HOME/hackintosh/usb/extdisp-extend-20261215/build-idrfix-x3.sh
UP=$HOME/src/xe-src/drm-kmod/drivers/gpu/drm/i915/i915_driver.c
SHA_X2=5b1869b38346293e213450cc451637faa78e41c41a6f6f97dfa150225680b85c
SHA_X3A=2edff6a7c4260e7f10898f9069e69450ddf56a950aac4a662854488c95a749f8
SHA_FC=afac5f62ea8bf15288d154dd96e1075974b477eb301cd2d600b7aca693e94530
P07=$SF/patches/07-xegfx-core-x3-extend-rev1.patch
P20=$SF/patches/20-xegfx-core-fastclose.patch
P22=$HERE/patches/22-xegfx-core-hdmi-audio-x3.patch
T="$W/NvGfx-hdmiaudio-x3"
build() { XEGFX_TREE="$1" bash "${2:-$BI3}" | sed -n 's/^idrfix: //p'; }
cc_one() {  # $1 tree, $2 overlay source: compile exactly like build-idrfix.sh's cc1 (same flags, same object name)
  local X=$1/gpu/xegfx
  (cd "$X" && TREE="$1" XEGFX_OVERLAY="$1/gpu/xkpi" SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk \
    python3 - i915 "$2" <<'PY'
import sys, os
sys.path.insert(0, "harness"); import score
score.OBJ = os.path.abspath("out/obj"); score.ensure_links()
_f = score.flags; score.flags = lambda m: _f(m) + ["-ffile-prefix-map=" + os.environ["TREE"] + "=" + os.environ["HOME"] + "/hackintosh/src/NvGfx-combined"]
r = score.compile_one((sys.argv[1], os.path.abspath(sys.argv[2]))); sys.exit(0 if r[2] else 1)
PY
  ) || { echo "compile of $2 failed" >&2; exit 1; }
}
(cd "$SF/patches" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "shutdown-fast-x3 patch checksums changed" >&2; exit 1; }
mkdir -p "$W"; rm -rf "$T"; cp -Rc "$SRC" "$T"
(cd "$T" && patch -p1 -s < "$VP/03-xegfx-core-applejpeg-key.patch" && patch -p1 -s < "$VP/05-xegfx-core-afterburner-prores-key.patch" \
   && patch -p1 -s < "$XP/06-xegfx-core-x2-extdisp-dsb-off.patch")
g1=$(build "$T" "$BI"); echo "gate 1 (03+05+X2 06): $g1"; [ "$g1" = "$SHA_X2" ] || { echo "gate 1 failed" >&2; exit 1; }
(cd "$T" && patch -p1 -s < "$P07")
g2=$(build "$T"); echo "gate 2 (+07 rev 1): $g2"; [ "$g2" = "$SHA_X3A" ] || { echo "gate 2 failed" >&2; exit 1; }
cp "$UP" "$T/gpu/xkpi/src/i915/i915_driver.c"
printf '%s\n' 'i915_driver.c                 # MIT; replaced by src/i915/ (HP shutdown-fast: postclose leaves freed objects to mm.free_work under xegfx.fastclose)' >> "$T/gpu/xkpi/exclude.txt"
cc_one "$T" "$T/gpu/xkpi/src/i915/i915_driver.c"; g3=$(build "$T"); echo "gate 3 (overlay move): $g3"; [ "$g3" = "$SHA_X3A" ] || { echo "gate 3 failed" >&2; exit 1; }
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$P20")
cc_one "$T" "$T/gpu/xkpi/src/i915/i915_driver.c"; g4=$(build "$T"); echo "gate 4 (+20 = installed core): $g4"
[ "$g4" = "$SHA_FC" ] || { echo "gate 4 failed" >&2; exit 1; }
(cd "$T" && patch -p1 -s -R --no-backup-if-mismatch < "$P20")
[ "${1:-}" = "--prep" ] && { echo "tree at gate 3 (20 reverted): $T"; exit 0; }
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$P22" && patch -p1 -s --no-backup-if-mismatch < "$P20")
O="$T/gpu/xegfx/out/obj/i915"
rm -f "$O/i915_driver.c.o" "$O/xg_display_hook.c.o" "$T/gpu/xegfx/out/link/xg_kext.cpp.o"
cc_one "$T" "$T/gpu/xkpi/src/i915/i915_driver.c"; c1=$(build "$T")
rm -f "$O/i915_driver.c.o" "$O/xg_display_hook.c.o" "$T/gpu/xegfx/out/link/xg_kext.cpp.o"
cc_one "$T" "$T/gpu/xkpi/src/i915/i915_driver.c"; c2=$(build "$T")
echo "patched (22 then 20): $c1 / $c2"; [ "$c1" = "$c2" ] || { echo "not reproducible" >&2; exit 1; }
NEW="$T/gpu/xegfx/out/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
# install-video-system.sh core markers + X2/X3 + fastclose + the new audio strings
grep -aq 'power-down request outside system sleep' "$B" && otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time \
  && grep -aq 'XeGfx M1: media GT gate' "$B" && grep -aq 'X1 mirror' "$B" && grep -aq 'XeGfx V2: VT nub' "$B" \
  && grep -aq 'AppleJPEGNumCores' "$B" && grep -aq 'IOAfterburnerProResDecode' "$B" && grep -aq 'kms: X2 health' "$B" \
  && grep -aq 'kms: X3 ' "$B" && grep -aq 'xegfx-kms-ext-kapi' "$B" \
  && grep -aq 'xegfx-fastclose' "$B" && grep -aq 'xegfx.fastclose' "$B" \
  && otool -tV -p _i915_driver_postclose "$B" | sed -n 3,80p | grep -q _linux_queue_work_on \
  && grep -aq 'A3 cdclk' "$B" && grep -aq 'A2 X3 set_mode' "$B" && grep -aq 'xgAudioCodecWake' "$B" \
  || { echo "marker check failed" >&2; exit 1; }
for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
codesign -v "$NEW"
mkdir -p "$HERE/core"; rm -rf "$HERE/core/XeGfx.kext"; ditto "$NEW" "$HERE/core/XeGfx.kext"
echo "core/XeGfx.kext: $(shasum -a 256 "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx" | cut -c1-64)"
dwarfdump --uuid "$HERE/core/XeGfx.kext/Contents/MacOS/XeGfx"
