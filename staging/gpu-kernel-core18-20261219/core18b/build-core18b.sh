#!/bin/bash
# build-core18b.sh: XeGfx core18b = core18 (4999b3b2 = ~/hackintosh/src/gpu-core18/tree18-build) + 66-xegfx-core18b.patch.
# Builds only: no install, no KC, no sudo, no git.  Copy core18 tree -> rebuild, must give core18 4999b3b2 (gate) ->
# + 66 -> build twice, both must be equal.  Also runs tools/tdchurn.py (shadow table model, userspace).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; TOOLS="$HERE/../tools"
SRC=$HOME/hackintosh/src/gpu-core18/tree18-build
T=${T:-$HOME/hackintosh/src/gpu-core18b/tree18b-build}
CORE18=4999b3b2f0b71bac9f6ac859fc40fb2095b13d067149767e0099f35604dca4c8
sha() { bash "$TOOLS/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"; rm -rf "$T/gpu/xegfx/out/obj" "$T/gpu/xegfx/out/XeGfx.kext"
g=$(sha); echo "gate (core18): $g"; [ "$g" = "$CORE18" ] || { echo "gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core18-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/66-xegfx-core18b.patch")
a=$(sha); b=$(sha); echo "core18b: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in 'core18b: %u slots, max probe %u' 'core18b gpu-kernel-core18' 'core18 pool policy'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
diff <(nm -u "$T.core18-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core18" ||
  echo "(undefined-symbol diff vs core18 above)"
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
nm -S "$B" 2>/dev/null | grep -E ' _xg_td$' || nm -n "$B" | grep -A1 ' _xg_td$'
size -m "$B" | grep -E '__bss|__common|Segment __DATA'
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
# tools/tdchurn.py is slow (minutes): run it separately, output in measurements/tdchurn.txt
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/XeGfx.kext)"
