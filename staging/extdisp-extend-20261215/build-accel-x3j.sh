#!/bin/bash
# build-accel-x3j.sh: XeGfxAccel 0.1.12 = 0.1.11 4cf2c9d0 (09..14 + 16..20)
#   + patches/21-xegfxaccel-x3j-ext-pipe-not-ready-skip.patch.  Builds only; works in a copy.
#   gate: copy + 09..14 + 16..20 must rebuild 4cf2c9d0 (0.1.11); then + 21 twice, same sha; stage accel/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
GS=$HOME/hackintosh/usb/gpu-sensors-20261215/patches
W=${W:-$HOME/hackintosh/src/extdisp-extend/accel-x3j-build}
BASE=4cf2c9d052457fa5b45f6c45ed9f0fd5496a4bdd2923bf2ad550b33d6615b806
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
K="$W/out/XeGfxAccel/26/XeGfxAccel.kext"; E="$W/out/XeGfxAccel/26/accel.err"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) >"$W/build.log" 2>&1 || { tail "$W/build.log" >&2; exit 1; }
          codesign -f -s - "$K" 2>/dev/null; shasum -a 256 "$K/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
for p in 09-xegfxaccel-x3-head5 10-xegfxaccel-gpu-sensors 11-xegfxaccel-x3b-modechange-all-pipes 12-xegfxaccel-gs2-memory-idleclock 13-xegfxaccel-gs3-gt-voltage; do
  (cd "$W/tree" && patch -p0 < "$GS/$p.patch" >/dev/null); done
(cd "$W/tree" && patch -p0 < "$HERE/patches/14-xegfxaccel-x3c-head5-fb-resource.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$HERE/patches/16-xegfxaccel-x3f-head5-readback-diag.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$HERE/patches/17-xegfxaccel-x3g-scanout-clflush.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$HERE/patches/18-xegfxaccel-x3h-dbuf-diag-noflush-default.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$HERE/patches/19-xegfxaccel-x3i-head5-async-copy.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$HERE/patches/20-xegfxaccel-x3r-rotated-copy.patch" >/dev/null)
g=$(build); echo "+09..14+16..20: $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild 0.1.11 4cf2c9d0: stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-base.txt"; wb=$(grep -c warning "$E" || true)
(cd "$W/tree" && patch -p0 < "$HERE/patches/21-xegfxaccel-x3j-ext-pipe-not-ready-skip.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$W/undef-base.txt" - || { echo "undefined symbols changed" >&2; exit 1; }
echo "warnings: base $wb, patched $(grep -c warning "$E" || true)"
grep -aq 'xegfxx3sync' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx3nosurfwrite' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xgGetScanoutInfo' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'is the external display, not ready yet' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'XeGfxAccel GS3' "$K/Contents/MacOS/XeGfxAccel" || { echo "marker check failed" >&2; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$K/Contents/Info.plist")" = 0.1.12 ] || { echo "version not 0.1.12" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/accel/XeGfxAccel.kext"; mkdir -p "$HERE/accel"; ditto "$K" "$HERE/accel/XeGfxAccel.kext"
echo "accel/XeGfxAccel.kext: $(shasum -a 256 "$HERE/accel/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64)"
