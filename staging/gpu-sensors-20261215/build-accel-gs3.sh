#!/bin/bash
# build-accel-gs3.sh: XeGfxAccel 0.1.5 = 0.1.4 2bd8eb47 (d035794a + 09 + 10 + 11 + 12 GS2) + patches/13 (GS3: GT voltage candidate, gated
#   ).  Builds only (no install, no sudo, no KC).
#   gate: copy + 09..12 must rebuild 2bd8eb47 (0.1.4 GS2); then + 13 twice, same sha; stage accel-gs3/
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
W=${W:-$HOME/hackintosh/src/gpu-sensors/accel-gs3-build}
BASE=2bd8eb473805b2f2bc9fed84e4841c98e0b0c86d4db907ba9ba2a1636cb87914
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
K="$W/out/XeGfxAccel/26/XeGfxAccel.kext"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) >"$W/build.log" 2>&1 || { tail "$W/build.log" >&2; exit 1; }
          codesign -f -s - "$K" 2>/dev/null; shasum -a 256 "$K/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
for p in 09-xegfxaccel-x3-head5 10-xegfxaccel-gpu-sensors 11-xegfxaccel-x3b-modechange-all-pipes 12-xegfxaccel-gs2-memory-idleclock; do
  (cd "$W/tree" && patch -p0 < "$HERE/patches/$p.patch" >/dev/null); done
g=$(build); echo "+09..12 (0.1.4): $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild 2bd8eb47: stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-base.txt"; wb=$(grep -c warning "$W/out/XeGfxAccel/26/accel.err" || true)
(cd "$W/tree" && patch -p0 < "$HERE/patches/13-xegfxaccel-gs3-gt-voltage.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$W/undef-base.txt" - || { echo "undefined symbols changed" >&2; exit 1; }
echo "warnings: base $wb, patched $(grep -c warning "$W/out/XeGfxAccel/26/accel.err" || true)"
grep -aq 'XeGfxAccel GS3' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'XeGfxAccel GS2' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'XeGfxAccel GS1' "$K/Contents/MacOS/XeGfxAccel" \
  && grep -aq 'xegfxx3noaccel' "$K/Contents/MacOS/XeGfxAccel" || { echo "marker check failed" >&2; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$K/Contents/Info.plist")" = 0.1.5 ] || { echo "version not 0.1.5" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/accel-gs3/XeGfxAccel.kext"; mkdir -p "$HERE/accel-gs3"; ditto "$K" "$HERE/accel-gs3/XeGfxAccel.kext"
echo "accel-gs3/XeGfxAccel.kext: $(shasum -a 256 "$HERE/accel-gs3/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64)"
