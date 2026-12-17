#!/bin/bash
# build-display-x7b.sh: XeGfxDisplay 0.7.2 (X7b) = 08 + 28 + 30 + 38 (0.7.1) + 39 (current mode follows IOFBTransform).  Was: build-display.sh: XeGfxDisplay 0.6.0 (X3) = installed 0.5.1 PI1 (aca207b0, source ~/hackintosh/src/display-info) +
# patches/08-xegfxdisplay-x3-ext-framebuffer.patch.  Builds only (no install, no sudo); works in a copy.
#   1. copy + build unmodified: must print aca207b0 (the installed binary: reproducibility gate)
#   2. + patch 08, build twice: same sha; stage display/XeGfxDisplay.kext
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/display-info
W=${W:-$HOME/hackintosh/src/extdisp-extend/display-x7b-build}
BASE=aca207b0a309304e686631ea63625abd46e42e0f0bc0ec3d008f470cd8fa29ac
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC/XeGfxDisplay" "$W/XeGfxDisplay"; rm -rf "$W/XeGfxDisplay/out"
build() { KEXTROOT="$W/XeGfxDisplay" bash "$SRC/tools/hp/build-xegfxdisplay.sh" >"$W/build.log" 2>&1 || { tail -20 "$W/build.log"; exit 1; }
          shasum -a 256 "$W/XeGfxDisplay/out/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64; }
g=$(build); echo "unmodified: $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild aca207b0: stop" >&2; exit 1; }
[ "${1:-}" = "--gate-only" ] && exit 0
(cd "$W/XeGfxDisplay" && patch -p1 < "$HERE/patches/08-xegfxdisplay-x3-ext-framebuffer.patch" >/dev/null && patch -p1 < "$HERE/patches/28-xegfxdisplay-x3q-panel-mode-ids.patch" >/dev/null && patch -p1 < "$HERE/patches/30-xegfxdisplay-x4-second-ext-fb.patch" >/dev/null && patch -p1 < "$HERE/patches/38-xegfxdisplay-x7-rotation-probe-options.patch" >/dev/null && patch -p1 < "$HERE/patches/39-xegfxdisplay-x7b-rotation-current-mode.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
grep -iE ' warning| error' "$W/build.log" && { echo "warnings in the build" >&2; exit 1; } || true
B="$W/XeGfxDisplay/out/XeGfxDisplay.kext"
grep -aq 'XeGfxExtFramebuffer' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq '0.5-m3d-pi1' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq 'X3q' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq 'fb-index %u, dependent' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq 'IOFBProbeOptions' "$B/Contents/MacOS/XeGfxDisplay" && grep -aq 'IOFBTransform' "$B/Contents/MacOS/XeGfxDisplay" || { echo "marker check failed" >&2; exit 1; }
codesign -v "$B"
rm -rf "$HERE/display-x7b/XeGfxDisplay.kext"; mkdir -p "$HERE/display-x7b"; ditto "$B" "$HERE/display-x7b/XeGfxDisplay.kext"
echo "display-x7b/XeGfxDisplay.kext: $(shasum -a 256 "$HERE/display-x7b/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay" | cut -c1-64)"
