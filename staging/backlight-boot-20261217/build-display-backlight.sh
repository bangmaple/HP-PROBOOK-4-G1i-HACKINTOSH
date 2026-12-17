#!/bin/bash
# build-display-backlight.sh: XeGfxDisplay 0.7.4 = installed 0.7.3 (b58682cf, boot-logo-20261217: display-info + patches
# 08 28 30 38 39 + 47) + patches/48 (B2: save the brightness to NVRAM, restore it when the panel is taken over).
# Builds only: no install, no sudo, no git.  Works in a copy (~/hackintosh/src/backlight-boot/display).
#   1. copy + 08..39 + 47 + build: must print b58682cf (the installed binary: reproducibility gate)
#   2. + patch 48, build twice: same sha; stage display-backlight/XeGfxDisplay.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/display-info
XP=$HOME/hackintosh/usb/extdisp-extend-20261215/patches
BL=$HOME/hackintosh/usb/boot-logo-20261217/patches
W=${W:-$HOME/hackintosh/src/backlight-boot/display}
BASE=b58682cf73ccd9ee613e35e4c49562ff5d65420c5cc403c21b67932a428ba22c
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC/XeGfxDisplay" "$W/XeGfxDisplay"; rm -rf "$W/XeGfxDisplay/out"
build() { KEXTROOT="$W/XeGfxDisplay" bash "$SRC/tools/hp/build-xegfxdisplay.sh" >"$W/build.log" 2>&1 || { tail -20 "$W/build.log" >&2; exit 1; }
          shasum -a 256 "$W/XeGfxDisplay/out/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64; }
for p in "$XP/08-xegfxdisplay-x3-ext-framebuffer" "$XP/28-xegfxdisplay-x3q-panel-mode-ids" "$XP/30-xegfxdisplay-x4-second-ext-fb" \
         "$XP/38-xegfxdisplay-x7-rotation-probe-options" "$XP/39-xegfxdisplay-x7b-rotation-current-mode" \
         "$BL/47-xegfxdisplay-fastboot-console-copy"; do
  (cd "$W/XeGfxDisplay" && patch -p1 -s < "$p.patch"); done
g=$(build); echo "gate (0.7.3 rebuilt): $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild b58682cf: stop" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
rm -rf "$W/pre"; cp -Rc "$W/XeGfxDisplay" "$W/pre"; rm -rf "$W/pre/out"
(cd "$W/XeGfxDisplay" && patch -p1 -s < "$HERE/patches/48-xegfxdisplay-backlight-save-restore.patch")
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
grep -iE ' warning| error' "$W/build.log" && { echo "warnings in the build" >&2; exit 1; } || true
B="$W/XeGfxDisplay/out/XeGfxDisplay.kext"
grep -aq 'B2: restored' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq 'xegfx-disp-bllevel' "$B/Contents/MacOS/XeGfxDisplay" || { echo "marker check failed" >&2; exit 1; }
nm -u "$B/Contents/MacOS/XeGfxDisplay" | sort > "$HERE/undef-display-backlight.txt"
nm -u /Library/Extensions/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | sort | diff - "$HERE/undef-display-backlight.txt" && echo "undefined symbols: same as installed" || echo "(undefined-symbol diff vs installed above)"
codesign -v "$B"
rm -rf "$HERE/display-backlight/XeGfxDisplay.kext"; mkdir -p "$HERE/display-backlight"; ditto "$B" "$HERE/display-backlight/XeGfxDisplay.kext"
echo "display-backlight/XeGfxDisplay.kext: $(shasum -a 256 "$HERE/display-backlight/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64)"
