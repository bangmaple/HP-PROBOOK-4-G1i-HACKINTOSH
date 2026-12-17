#!/bin/bash
# build-accel-gs2.sh: XeGfxAccel 0.1.4 = 0.1.3 10eb6f93 (d035794a + 09 X3 + 10 GS1 + 11 X3b) + patches/12 (GS2: GPU memory
#   keys + idle Core Clock).  Builds only (no install, no sudo, no KC).  Works in a copy under ~/hackintosh/src/gpu-sensors.
#   gate: copy + 09 + 10 + 11 must rebuild 10eb6f93 (extdisp-extend X3b, the 0.1.3 base); then + 12 twice, same sha; stage.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
W=${W:-$HOME/hackintosh/src/gpu-sensors/accel-gs2-build}
BASE=10eb6f93353be133459d18b733e2e2d615000a6d69160f32f1b5afad17a92995
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
K="$W/out/XeGfxAccel/26/XeGfxAccel.kext"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) >"$W/build.log" 2>&1 || { tail "$W/build.log" >&2; exit 1; }
          codesign -f -s - "$K" 2>/dev/null; shasum -a 256 "$K/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
for p in 09-xegfxaccel-x3-head5 10-xegfxaccel-gpu-sensors 11-xegfxaccel-x3b-modechange-all-pipes; do
  (cd "$W/tree" && patch -p0 < "$HERE/patches/$p.patch" >/dev/null); done
g=$(build); echo "+09+10+11 (0.1.3): $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild 10eb6f93: stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-base.txt"; wb=$(grep -c warning "$W/out/XeGfxAccel/26/accel.err" || true)
(cd "$W/tree" && patch -p0 < "$HERE/patches/12-xegfxaccel-gs2-memory-idleclock.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$W/undef-base.txt" - || { echo "undefined symbols changed" >&2; exit 1; }
echo "warnings: base $wb, patched $(grep -c warning "$W/out/XeGfxAccel/26/accel.err" || true)"
grep -aq 'XeGfxAccel GS2' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'XeGfxAccel GS1' "$K/Contents/MacOS/XeGfxAccel" \
  && grep -aq 'xegfxx3noaccel' "$K/Contents/MacOS/XeGfxAccel" || { echo "marker check failed" >&2; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$K/Contents/Info.plist")" = 0.1.4 ] || { echo "version not 0.1.4" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/accel-gs2/XeGfxAccel.kext"; mkdir -p "$HERE/accel-gs2"; ditto "$K" "$HERE/accel-gs2/XeGfxAccel.kext"
echo "accel-gs2/XeGfxAccel.kext: $(shasum -a 256 "$HERE/accel-gs2/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64)"
