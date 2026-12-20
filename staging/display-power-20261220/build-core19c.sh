#!/bin/bash
# build-core19c.sh: XeGfx core19c (0.0.55) = core18c (0c2dcfcb) + 68 + 69 (= core19b 383a1df0, gate) + 70-xegfx-core19c.patch,
# and XeGfxAccel 0.1.30 = installed h11 accel 0.1.29 (28be179c, gate) + 71-xegfxaccel-0.1.30.patch.
# Builds only: no install, no KC, no sudo, no git.  Each stage is built twice and must be byte-identical.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; TOOLS="$HERE/tools"
SRC=$HOME/hackintosh/src/gpu-core18c/tree18c-build
T=${T:-$HOME/hackintosh/src/gpu-core19c/tree19c-final}
AS=${AS:-$HOME/hackintosh/src/gpu-core19c/accel-final}
ACCEL_SRC=$HOME/hackintosh/src/h11-rotscale/accel-tree
CORE18C=0c2dcfcbeeb8356901c773e9fa8f43ef3e71335fcd2d6c1eb4be318a244c1c01
CORE19B=383a1df0a33e0cb101195a377d57959dca2db40978b9436af489039e5db68585
ACCEL1029=28be179c0b015712dd79a2e241d3fcccc11754cfa93649e4c1a46ef1bcc783cb
sha() { bash "$TOOLS/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
[ ! -e "$AS" ] || { echo "$AS exists; remove it or set AS=" >&2; exit 1; }
cp -Rc "$SRC" "$T"; rm -rf "$T/gpu/xegfx/out/obj" "$T/gpu/xegfx/out/XeGfx.kext"
g=$(sha); echo "gate (core18c): $g"; [ "$g" = "$CORE18C" ] || { echo "gate failed" >&2; exit 1; }
(cd "$T" && patch -p1 -s --no-backup-if-mismatch -d . < "$HERE/68-xegfx-core19.patch")
(cd "$T" && patch -p1 -s --no-backup-if-mismatch -d . < "$HERE/69-xegfx-core19b.patch")
g=$(sha); echo "gate (core19b = 18c + 68 + 69): $g"; [ "$g" = "$CORE19B" ] || { echo "core19b gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core19b-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch -d . < "$HERE/70-xegfx-core19c.patch")
a=$(sha); b=$(sha); echo "core19c: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in 'core19c gpu-display-power-20261220' 'xegfx_dc' 'xegfx_psr_info' 'xgPsrFlush' 'GSC proxy not started: no MEI component' 'mtl_dmc.bin'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
grep -aq 'GSC proxy handler failed to init' "$B" || { echo "upstream GSC error string gone (the real-failure branch must stay)" >&2; exit 1; }
[ -f "$T/gpu/xegfx/out/XeGfx.kext/Contents/Resources/mtl_dmc.bin" ] || { echo "mtl_dmc.bin not in Resources" >&2; exit 1; }
diff <(nm -u "$T.core19b-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core19b (no new imports)" || { echo "undefined-symbol diff vs core19b above" >&2; exit 1; }
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" 2>/dev/null | grep CFBundleVersion || plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core19c/XeGfx.kext)"
# ---- accel 0.1.30 ----
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX15.4.sdk
abuild() { rm -rf "$AS/out"; (cd "$AS/tree" && OUTROOT="$AS/out" bash build/nvgfx/build_nvaccel.sh xegfxaccel) > "$AS/build.log" 2>&1 || { tail "$AS/build.log"; echo "accel build failed" >&2; exit 1; }
  codesign -f -s - "$AS/out/XeGfxAccel/26/XeGfxAccel.kext" 2>/dev/null; shasum -a 256 "$AS/out/XeGfxAccel/26/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | cut -c1-64; }
mkdir -p "$AS"; cp -Rc "$ACCEL_SRC" "$AS/tree"
g=$(abuild); echo "gate (accel 0.1.29): $g"; [ "$g" = "$ACCEL1029" ] || { echo "accel gate failed" >&2; exit 1; }
nm -u "$AS/out/XeGfxAccel/26/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel" | sort > "$AS/undef-0129.txt"
(cd "$AS/tree" && patch -p1 -s --no-backup-if-mismatch < "$HERE/71-xegfxaccel-0.1.30.patch")
a=$(abuild); b=$(abuild); echo "accel 0.1.30: $a / $b"; [ "$a" = "$b" ] || { echo "accel not reproducible" >&2; exit 1; }
K="$AS/out/XeGfxAccel/26/XeGfxAccel.kext"
nm -u "$K/Contents/MacOS/XeGfxAccel" | sort | diff "$AS/undef-0129.txt" - && echo "accel undefined symbols identical to 0.1.29"
grep -aq 'xgPsrFlush' "$K/Contents/MacOS/XeGfxAccel" || { echo "accel marker check failed" >&2; exit 1; }
plutil -p "$K/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$K"
echo "built: $K (stage: ditto it to $HERE/core19c/XeGfxAccel.kext)"
