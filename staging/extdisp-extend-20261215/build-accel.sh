#!/bin/bash
# build-accel.sh: XeGfxAccel 0.1.1 (X3 head 5) = installed 0.1 (d035794a, kexts/NVRM/accel/nvrm-accel.cpp, the same in
# every NvGfx tree here) + patches/09-xegfxaccel-x3-head5.patch.  Builds only; works in a copy (cp -Rc).
#   1. copy + build unmodified + ad-hoc sign: must print d035794a (installed binary: reproducibility gate)
#   2. + patch 09, build twice, sign: same sha; stage accel/XeGfxAccel.kext
# Needs ~/src/deps/open-gpu-610.57.04 (headers only), SDK MacOSX15.4.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
W=${W:-$HOME/hackintosh/src/extdisp-extend/accel-build}
BASE=d035794a1aa913ba5b6f05a3c954690dd0a53fd4346802acaefd0a70f0e2e8a5
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) >"$W/build.log" 2>&1 || { tail "$W/build.log"; exit 1; }
          codesign -f -s - "$W/out/XeGfxAccel/26/XeGfxAccel.kext" 2>/dev/null
          shasum -a 256 "$W/out/XeGfxAccel/26/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
g=$(build); echo "unmodified: $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild d035794a: stop" >&2; exit 1; }
nm -u "$W/out/XeGfxAccel/26/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-base.txt"
[ "${1:-}" = "--gate-only" ] && exit 0
(cd "$W/tree" && patch -p0 < "$HERE/patches/09-xegfxaccel-x3-head5.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
K="$W/out/XeGfxAccel/26/XeGfxAccel.kext"
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$W/undef-base.txt" - || { echo "undefined symbols changed" >&2; exit 1; }
grep -aq 'XeGfxExtFramebuffer' "$K/Contents/MacOS/XeGfxAccel" || { echo "marker check failed" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/accel/XeGfxAccel.kext"; mkdir -p "$HERE/accel"; ditto "$K" "$HERE/accel/XeGfxAccel.kext"
echo "accel/XeGfxAccel.kext: $(shasum -a 256 "$HERE/accel/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64)"
