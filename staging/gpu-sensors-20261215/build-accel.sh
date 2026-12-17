#!/bin/bash
# build-accel.sh: XeGfxAccel 0.1.2 (GPU sensors for iStat Menus / Activity Monitor) =
#   kexts/NVRM/accel/nvrm-accel.cpp (installed 0.1 d035794a, same md5 in every NvGfx tree)
#   + patches/09-xegfxaccel-x3-head5.patch (extdisp-extend X3, installed 0.1.1 609ca54f)
#   + patches/10-xegfxaccel-gpu-sensors.patch (this stage)
# Builds only (no install, no sudo, no KC).  Works in a copy (cp -Rc) under ~/hackintosh/src/gpu-sensors.
#   gate 1: unmodified copy must rebuild d035794a;  gate 2: + patch 09 must rebuild 609ca54f (the INSTALLED accel)
#   then + patch 10 twice: identical sha; undefined symbols checked; stage accel/XeGfxAccel.kext
# Needs ~/src/deps/open-gpu-610.57.04 (headers only, via kext_flags.sh), SDK MacOSX15.4.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
W=${W:-$HOME/hackintosh/src/gpu-sensors/accel-build}
BASE=d035794a1aa913ba5b6f05a3c954690dd0a53fd4346802acaefd0a70f0e2e8a5
X3=609ca54f5d7d49e1292b6a98900c282b28ccc60f738a9cbeaeed9af094138029
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
K="$W/out/XeGfxAccel/26/XeGfxAccel.kext"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) >"$W/build.log" 2>&1 || { tail "$W/build.log" >&2; exit 1; }
          codesign -f -s - "$K" 2>/dev/null
          shasum -a 256 "$K/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
g=$(build); echo "unmodified: $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild d035794a: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$HERE/patches/09-xegfxaccel-x3-head5.patch" >/dev/null)
g=$(build); echo "+09 (installed X3 accel): $g"; [ "$g" = "$X3" ] || { echo "+09 does not rebuild the installed 609ca54f: stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-base.txt"
grep -c warning "$W/out/XeGfxAccel/26/accel.err" > "$W/warn-base.txt" || true
[ "${1:-}" = "--gate-only" ] && exit 0
(cd "$W/tree" && patch -p0 < "$HERE/patches/10-xegfxaccel-gpu-sensors.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$W/undef-base.txt" - > "$W/undef-diff.txt" || true
echo "undefined-symbol changes (expected: + OSSerializer::forTarget, OSSerialize::withCapacity, OSUnserializeXML, IOMemoryDescriptor::withPhysicalAddress, IOSimpleLock*):"; cat "$W/undef-diff.txt"
echo "warnings: base $(cat "$W/warn-base.txt"), patched $(grep -c warning "$W/out/XeGfxAccel/26/accel.err" || true)"
grep -aq 'XeGfxAccel GS1' "$K/Contents/MacOS/XeGfxAccel" || { echo "marker check failed" >&2; exit 1; }
grep -aq 'XeGfxExtFramebuffer' "$K/Contents/MacOS/XeGfxAccel" || { echo "X3 marker missing" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/accel/XeGfxAccel.kext"; mkdir -p "$HERE/accel"; ditto "$K" "$HERE/accel/XeGfxAccel.kext"
echo "accel/XeGfxAccel.kext: $(shasum -a 256 "$HERE/accel/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64)"
