#!/bin/bash
# build-accel-x3b.sh: XeGfxAccel 0.1.3 = installed 0.1.2 bb028fe3 (gpu-sensors-20261215: d035794a + 09 + 10)
#   + patches/11-xegfxaccel-x3b-modechange-all-pipes.patch.  Builds only; works in a copy.
#   gate: copy + gpu-sensors' 09 + 10 must rebuild bb028fe3 (the installed accel); then + 11 twice, same sha; stage.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
GS=$HOME/hackintosh/usb/gpu-sensors-20261215/patches
W=${W:-$HOME/hackintosh/src/extdisp-extend/accel-x3b-build}
BASE=bb028fe3e5894787ebf908a7719f9e717e894747578524575156a78af0087cb2
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
K="$W/out/XeGfxAccel/26/XeGfxAccel.kext"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) >"$W/build.log" 2>&1 || { tail "$W/build.log" >&2; exit 1; }
          codesign -f -s - "$K" 2>/dev/null; shasum -a 256 "$K/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
(cd "$W/tree" && patch -p0 < "$GS/09-xegfxaccel-x3-head5.patch" >/dev/null && patch -p0 < "$GS/10-xegfxaccel-gpu-sensors.patch" >/dev/null)
g=$(build); echo "+09+10: $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild the installed bb028fe3: stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-base.txt"; wb=$(grep -c warning "$W/out/XeGfxAccel/26/accel.err" || true)
(cd "$W/tree" && patch -p0 < "$HERE/patches/11-xegfxaccel-x3b-modechange-all-pipes.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$W/undef-base.txt" - || { echo "undefined symbols changed" >&2; exit 1; }
echo "warnings: base $wb, patched $(grep -c warning "$W/out/XeGfxAccel/26/accel.err" || true)"
grep -aq 'xegfxx3noaccel' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'XeGfxAccel GS1' "$K/Contents/MacOS/XeGfxAccel" || { echo "marker check failed" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/accel/XeGfxAccel.kext"; mkdir -p "$HERE/accel"; ditto "$K" "$HERE/accel/XeGfxAccel.kext"
echo "accel/XeGfxAccel.kext: $(shasum -a 256 "$HERE/accel/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64)"
