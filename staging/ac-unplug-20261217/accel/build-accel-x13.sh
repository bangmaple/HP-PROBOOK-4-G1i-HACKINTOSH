#!/bin/bash
# build-accel-x13.sh: XeGfxAccel 0.1.25 (X13: never scan out an unfinished composite) = 0.1.24 57d9411e (installed, ui-smooth-20261216 patches/46) + patches/47.
#   The chain first rebuilds 0.1.21..0.1.24 bit-exact (hash gates), then applies 47 twice-built.  Builds only; works in a copy.
#   New imports allowed: IOSurface::increment_use_count(), IOSurface::decrement_use_count().  Builds only; works in a copy.  Chain copied from extdisp-extend-20261215/build-accel-x9.sh.
#   + patches/26-xegfxaccel-s1-sleep-gate-head5.patch (sleep-audit-20261215 patch 23 "S1").  Builds only; works in a copy.
#   gate: copy + 09..14 + 16..21 must rebuild 99923fcc (0.1.12); then + 26 twice, same sha; stage accel/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
UI=$HOME/hackintosh/usb/ui-smooth-20261216
EXT=$HOME/hackintosh/usb/extdisp-extend-20261215
SRC=$HOME/hackintosh/src/idrfix/NvGfx-idrfix
GS=$HOME/hackintosh/usb/gpu-sensors-20261215/patches
W=${W:-$HOME/hackintosh/src/ac-unplug-20261217/accel/x13-build}
BASE=99923fcc9728294a6dda6b3dceef8c3a067258ed827f617ad4137a33897976d4
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
rm -rf "$W"; mkdir -p "$W"; cp -Rc "$SRC" "$W/tree"
K="$W/out/XeGfxAccel/26/XeGfxAccel.kext"; E="$W/out/XeGfxAccel/26/accel.err"
build() { rm -rf "$W/out"; (cd "$W/tree" && OUTROOT="$W/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) >"$W/build.log" 2>&1 || { tail "$W/build.log" >&2; exit 1; }
          codesign -f -s - "$K" 2>/dev/null; shasum -a 256 "$K/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
for p in 09-xegfxaccel-x3-head5 10-xegfxaccel-gpu-sensors 11-xegfxaccel-x3b-modechange-all-pipes 12-xegfxaccel-gs2-memory-idleclock 13-xegfxaccel-gs3-gt-voltage; do
  (cd "$W/tree" && patch -p0 < "$GS/$p.patch" >/dev/null); done
(cd "$W/tree" && patch -p0 < "$EXT/patches/14-xegfxaccel-x3c-head5-fb-resource.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$EXT/patches/16-xegfxaccel-x3f-head5-readback-diag.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$EXT/patches/17-xegfxaccel-x3g-scanout-clflush.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$EXT/patches/18-xegfxaccel-x3h-dbuf-diag-noflush-default.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$EXT/patches/19-xegfxaccel-x3i-head5-async-copy.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$EXT/patches/20-xegfxaccel-x3r-rotated-copy.patch" >/dev/null)
(cd "$W/tree" && patch -p0 < "$EXT/patches/21-xegfxaccel-x3j-ext-pipe-not-ready-skip.patch" >/dev/null)
g=$(build); echo "+09..14+16..21: $g"; [ "$g" = "$BASE" ] || { echo "does not rebuild 0.1.12 99923fcc: stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-base.txt"; wb=$(grep -c warning "$E" || true)
(cd "$W/tree" && patch -p0 < "$EXT/patches/26-xegfxaccel-s1-sleep-gate-head5.patch" >/dev/null)
g=$(build); echo "+26 (0.1.13): $g"; [ "$g" = cab4c4f4717be66eaa44d700c5a0891e5132451bc84fcca968d3358b4e88ca4e ] || { echo "does not rebuild 0.1.13 cab4c4f4: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/31-xegfxaccel-x4-head6.patch" >/dev/null)
g=$(build); echo "+31 (0.1.14): $g"; [ "$g" = 4935e2c94d551bc18c61b27ede5fdd1f075df69d6592137c002dff9956f8a5a5 ] || { echo "does not rebuild 0.1.14 4935e2c9: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/33-xegfxaccel-x5-ext-zero-copy.patch" >/dev/null)
g=$(build); echo "+33 (0.1.15): $g"; [ "$g" = 35e47bea3b1adad287c6492b281a3e09d02819da443335db571a4c7d64bca1f0 ] || { echo "does not rebuild 0.1.15 35e47bea: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/35-xegfxaccel-x6-late-ext-pipe.patch" >/dev/null)
g=$(build); echo "+35 (0.1.16): $g"; [ "$g" = f3398973b95863dc4cd2513bd46d27cd22d5feb67521476e123bcc372c8510e7 ] || { echo "does not rebuild 0.1.16 f3398973: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/37-xegfxaccel-x7-pipelined-flip-gtlimit.patch" >/dev/null)
g=$(build); echo "+37 (0.1.17): $g"; [ "$g" = 59684fa34c9b78550e6f4428e21be7ce057fa07861d6dde2510e7ac781758305 ] || { echo "does not rebuild 0.1.17 59684fa3: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/40-xegfxaccel-x7b-prerotated-frames.patch" >/dev/null)
g=$(build); echo "+40 (0.1.18): $g"; [ "$g" = 8edf0ec11de84d64d358032a3d8c4332f813d94521ee4e5fb6ada2e853c4608f ] || { echo "does not rebuild 0.1.18 8edf0ec1: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/41-xegfxaccel-x8-surface-diag.patch" >/dev/null)
g=$(build); echo "+41 (0.1.19): $g"; [ "$g" = 93a76e11706e44f9fb00804ed3cd6ca1b4c0fdc5a8fc310b679d81361e7d7895 ] || { echo "does not rebuild 0.1.19 93a76e11: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/42-xegfxaccel-x8b-per-txn-complete.patch" >/dev/null)
g=$(build); echo "+42 (0.1.20): $g"; [ "$g" = 2f2295b0bae93fddb51249beccaba522af2cd359433cb7df59fe31d40eabdc90 ] || { echo "does not rebuild 0.1.20 2f2295b0: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$EXT/patches/43-xegfxaccel-x9-jit-latch-wait.patch" >/dev/null)
g=$(build); echo "+43 (0.1.21): $g"; [ "$g" = 4a61b4797a5df4e048d8e450426646ce7f1ba9f78f020e2ef82afbd63f9ca400 ] || { echo "does not rebuild 0.1.21 4a61b479 (installed): stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-x9.txt"; wb=$(grep -c warning "$E" || true)
(cd "$W/tree" && patch -p0 < "$UI/patches/44-xegfxaccel-x10-head4-two-in-flight.patch" >/dev/null)
g=$(build); echo "+44 (0.1.22): $g"; [ "$g" = b08b493488cb023fd65b07efde6598ffe16ab1c038e50f4d5e64c402eecca38c ] || { echo "does not rebuild 0.1.22 b08b4934: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$UI/patches/45-xegfxaccel-x11-head4-shadow-scanout.patch" >/dev/null)
g=$(build); echo "+45 (0.1.23): $g"; [ "$g" = 51b4464a4455e96f5f571453d45993f48946c2a2993f655edcd81b54474bc23f ] || { echo "does not rebuild 0.1.23 51b4464a: stop" >&2; exit 1; }
(cd "$W/tree" && patch -p0 < "$UI/patches/46-xegfxaccel-x12-head4-copy-ahead.patch" >/dev/null)
g=$(build); echo "+46 (0.1.24): $g"; [ "$g" = 57d9411e3111f077e2a7a03fcc970b8289cb7f0be4696a01b20afd220fe83794 ] || { echo "does not rebuild 0.1.24 57d9411e (installed): stop" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort > "$W/undef-x12.txt"; wb=$(grep -c warning "$E" || true)
(cd "$W/tree" && patch -p0 < "$HERE/patches/47-xegfxaccel-x13-no-unfinished-scanout.patch" >/dev/null)
a=$(build); b=$(build); echo "patched: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$W/undef-x12.txt" - || { echo "undefined symbols changed" >&2; exit 1; }
echo "warnings: base $wb, patched $(grep -c warning "$E" || true)"
grep -aq 'xegfxx3sync' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx3nosurfwrite' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xgGetScanoutInfo' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'head-5 worker gated' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X4 head %u' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X5: head %u zero-copy ON' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X6: external head' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx3latchwait' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X7 GT limit' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X7b: head %u: WindowServer rotates' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X8: head %u' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx8txn' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx3pipe2' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'XeGfxAccel GS3' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx10' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X10: two frames in flight' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx11' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X11: shadow scanout' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx12' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'xegfxx13' "$K/Contents/MacOS/XeGfxAccel" && grep -aq 'X13: 8 frames in a row' "$K/Contents/MacOS/XeGfxAccel" || { echo "marker check failed" >&2; exit 1; }
[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$K/Contents/Info.plist")" = 0.1.25 ] || { echo "version not 0.1.25" >&2; exit 1; }
codesign -v "$K"
rm -rf "$HERE/accel-x13/XeGfxAccel.kext"; mkdir -p "$HERE/accel-x13"; ditto "$K" "$HERE/accel-x13/XeGfxAccel.kext"
echo "accel-x13/XeGfxAccel.kext: $(shasum -a 256 "$HERE/accel-x13/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64)"
