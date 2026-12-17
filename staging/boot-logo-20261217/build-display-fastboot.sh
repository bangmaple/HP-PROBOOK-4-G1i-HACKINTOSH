#!/bin/bash
# build-display-fastboot.sh: XeGfxDisplay 0.7.3 = installed 0.7.2 (148625e7, extdisp-extend build-display-x7b.sh:
# display-info 0.5.1 PI1 + patches 08 28 30 38 39) + patches/47 (xegfxfastboot bit 2: the boot console image goes into
# our scanout before the first present).  Builds only: no install, no sudo, no git.  Works in a copy.
#   1. copy + 08..39 + build: must print 148625e7 (the installed binary: reproducibility gate)
#   2. + patch 47, build twice: same sha; stage display-fastboot/XeGfxDisplay.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/display-info
XP=$HOME/hackintosh/usb/extdisp-extend-20261215/patches
W=${W:-$HOME/hackintosh/src/boot-logo/display}
BASE=148625e71a855fd4935c0bbe8e42f8457bf7b8bac713a1bc4f2e54b4861c7f50
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC/XeGfxDisplay" "$W/XeGfxDisplay"; rm -rf "$W/XeGfxDisplay/out"
build() { KEXTROOT="$W/XeGfxDisplay" bash "$SRC/tools/hp/build-xegfxdisplay.sh" >"$W/build.log" 2>&1 || { tail -20 "$W/build.log" >&2; exit 1; }
          shasum -a 256 "$W/XeGfxDisplay/out/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64; }
for p in 08-xegfxdisplay-x3-ext-framebuffer 28-xegfxdisplay-x3q-panel-mode-ids 30-xegfxdisplay-x4-second-ext-fb \
         38-xegfxdisplay-x7-rotation-probe-options 39-xegfxdisplay-x7b-rotation-current-mode; do
  (cd "$W/XeGfxDisplay" && patch -p1 -s < "$XP/$p.patch"); done
g=$(build); echo "gate (0.7.2 rebuilt): $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild 148625e7: stop" >&2; exit 1; }
[ "${1:-}" = "--gate" ] && exit 0
(cd "$W/XeGfxDisplay" && patch -p1 -s < "$HERE/patches/47-xegfxdisplay-fastboot-console-copy.patch")
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
grep -iE ' warning| error' "$W/build.log" && { echo "warnings in the build" >&2; exit 1; } || true
B="$W/XeGfxDisplay/out/XeGfxDisplay.kext"
grep -aq 'IOFBTransform' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq 'fastboot: boot console' "$B/Contents/MacOS/XeGfxDisplay" || { echo "marker check failed" >&2; exit 1; }
nm -u "$B/Contents/MacOS/XeGfxDisplay" | sort > "$HERE/undef-display-fastboot.txt"
nm -u /Library/Extensions/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | sort | diff - "$HERE/undef-display-fastboot.txt" || echo "(undefined-symbol diff vs 148625e7 above)"
codesign -v "$B"
rm -rf "$HERE/display-fastboot/XeGfxDisplay.kext"; mkdir -p "$HERE/display-fastboot"; ditto "$B" "$HERE/display-fastboot/XeGfxDisplay.kext"
echo "display-fastboot/XeGfxDisplay.kext: $(shasum -a 256 "$HERE/display-fastboot/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64)"
