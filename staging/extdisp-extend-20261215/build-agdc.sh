#!/bin/bash
# build-agdc.sh: XeGfxAGDC 0.1.1 = installed 0.1 dda3c30e (kexts/NVRMAGDC, NMX_XEGFX) + patches/15 (X3e: the 0x980 slot
#   table also lists XeGfxExtFramebuffer).  Builds only; works in a copy.  gate: unmodified must rebuild dda3c30e (ad-hoc signed).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
W=${W:-$HOME/hackintosh/src/extdisp-extend/agdc-build}
BASE=dda3c30e4fabee30f983a4db1e4b0ec7e830e3ebe1accda41148ab251b519ad9
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
K="$W/out/XeGfxAGDC/XeGfxAGDC.kext"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_xegfxagdc.sh) >"$W/build.log" 2>&1 || { cat "$W/build.log" >&2; exit 1; }
          codesign -f -s - "$K" 2>/dev/null; shasum -a 256 "$K/Contents/MacOS/XeGfxAGDC" | cut -c1-64; }
g=$(build); echo "unmodified: $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild the installed dda3c30e: stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAGDC" | sort > "$W/undef-base.txt"; wb=$(grep -c warning "$W/out/XeGfxAGDC/cc.err" || true)
(cd "$W/tree" && patch -p0 < "$HERE/patches/15-xegfxagdc-x3e-ext-framebuffer-slot.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAGDC" | sort | diff "$W/undef-base.txt" - || { echo "undefined symbols changed" >&2; exit 1; }
echo "warnings: base $wb, patched $(grep -c warning "$W/out/XeGfxAGDC/cc.err" || true)"
grep -aq 'XeGfxExtFramebuffer' "$K/Contents/MacOS/XeGfxAGDC" || { echo "marker check failed" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/agdc/XeGfxAGDC.kext"; mkdir -p "$HERE/agdc"; ditto "$K" "$HERE/agdc/XeGfxAGDC.kext"
echo "agdc/XeGfxAGDC.kext: $(shasum -a 256 "$HERE/agdc/XeGfxAGDC.kext/Contents/MacOS/XeGfxAGDC" | cut -c1-64)"
