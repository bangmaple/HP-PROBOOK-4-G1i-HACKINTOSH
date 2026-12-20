#!/bin/bash
# build-core19.sh: XeGfx core19b = core18c (0c2dcfcb) + 68-xegfx-core19.patch + 69-xegfx-core19b.patch (registers sysctl__debug_xegfx_psr).
# Builds only: no install, no KC, no sudo, no git.  Gate: core18c tree rebuilt must give 0c2dcfcb; + 68 -> build twice, equal.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; TOOLS="$HERE/tools"
SRC=$HOME/hackintosh/src/gpu-core18c/tree18c-build
T=${T:-$HOME/hackintosh/src/gpu-core19b/tree19b-build}
CORE18C=0c2dcfcbeeb8356901c773e9fa8f43ef3e71335fcd2d6c1eb4be318a244c1c01
sha() { bash "$TOOLS/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"; rm -rf "$T/gpu/xegfx/out/obj" "$T/gpu/xegfx/out/XeGfx.kext"
g=$(sha); echo "gate (core18c): $g"; [ "$g" = "$CORE18C" ] || { echo "gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core18c-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch -d . < "$HERE/68-xegfx-core19.patch")
(cd "$T" && patch -p1 -s --no-backup-if-mismatch -d . < "$HERE/69-xegfx-core19b.patch")
a=$(sha); b=$(sha); echo "core19b: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in 'core19b gpu-display-power-20261220' 'xegfx-disp-psr' 'xegfx-disp-nodmc' 'xegfx_psr' 'mtl_dmc.bin' 'registers sysctl__debug_xegfx_psr'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
[ -f "$T/gpu/xegfx/out/XeGfx.kext/Contents/Resources/mtl_dmc.bin" ] || { echo "mtl_dmc.bin not in Resources" >&2; exit 1; }
diff <(nm -u "$T.core18c-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core18c (core19 import set)" || echo "(undefined-symbol diff vs core18c above)"
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Info.plist" 2>/dev/null | grep CFBundleVersion || plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core19b/XeGfx.kext)"
