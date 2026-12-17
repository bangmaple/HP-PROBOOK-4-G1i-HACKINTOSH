#!/bin/bash
# build-display-sleepblank.sh: XeGfxDisplay 0.7.5 = installed 0.7.4 (1069dd38, backlight-boot-20261217: display-info +
# 08 28 30 38 39 + 47 + 48) + patches/57 (B3: backlight dark at display-off and at sleep entry).
# Builds only: no install, no sudo, no git.  Works in a copy (~/hackintosh/src/sleep-blank/display).
#   1. copy + 08..48 + build: must print 1069dd38 (the installed binary: reproducibility gate)
#   2. + patch 57, build twice: same sha; stage display-sleepblank/XeGfxDisplay.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/display-info
XP=$HOME/hackintosh/usb/extdisp-extend-20261215/patches
BL=$HOME/hackintosh/usb/boot-logo-20261217/patches
BB=$HOME/hackintosh/usb/backlight-boot-20261217/patches
W=${W:-$HOME/hackintosh/src/sleep-blank/display}
BASE=1069dd384bf08efa9cef58f09484e1f68e66d284dff63580e6278b8417ee5361
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC/XeGfxDisplay" "$W/XeGfxDisplay"; rm -rf "$W/XeGfxDisplay/out"
build() { KEXTROOT="$W/XeGfxDisplay" bash "$SRC/tools/hp/build-xegfxdisplay.sh" >"$W/build.log" 2>&1 || { tail -20 "$W/build.log" >&2; exit 1; }
          shasum -a 256 "$W/XeGfxDisplay/out/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64; }
for p in "$XP/08-xegfxdisplay-x3-ext-framebuffer" "$XP/28-xegfxdisplay-x3q-panel-mode-ids" "$XP/30-xegfxdisplay-x4-second-ext-fb" \
         "$XP/38-xegfxdisplay-x7-rotation-probe-options" "$XP/39-xegfxdisplay-x7b-rotation-current-mode" \
         "$BL/47-xegfxdisplay-fastboot-console-copy" "$BB/48-xegfxdisplay-backlight-save-restore"; do
  (cd "$W/XeGfxDisplay" && patch -p1 -s < "$p.patch"); done
g=$(build); echo "gate (0.7.4 rebuilt): $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild 1069dd38: stop" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
rm -rf "$W/pre"; cp -Rc "$W/XeGfxDisplay" "$W/pre"; rm -rf "$W/pre/out"
(cd "$W/XeGfxDisplay" && patch -p1 -s < "$HERE/patches/57-xegfxdisplay-sleep-blank.patch")
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
grep -iE ' warning| error' "$W/build.log" && { echo "warnings in the build" >&2; exit 1; } || true
B="$W/XeGfxDisplay/out/XeGfxDisplay.kext"
grep -aq 'B2: restored' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq 'B3: ' "$B/Contents/MacOS/XeGfxDisplay" || { echo "marker check failed" >&2; exit 1; }
nm -u "$B/Contents/MacOS/XeGfxDisplay" | sort > "$HERE/undef-display-sleepblank.txt"
nm -u /Library/Extensions/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | sort | diff - "$HERE/undef-display-sleepblank.txt" && echo "undefined symbols: same as installed" || echo "(undefined-symbol diff vs installed above)"
codesign -v "$B"
rm -rf "$HERE/display-sleepblank/XeGfxDisplay.kext"; mkdir -p "$HERE/display-sleepblank"; ditto "$B" "$HERE/display-sleepblank/XeGfxDisplay.kext"
echo "display-sleepblank/XeGfxDisplay.kext: $(shasum -a 256 "$HERE/display-sleepblank/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64)"
