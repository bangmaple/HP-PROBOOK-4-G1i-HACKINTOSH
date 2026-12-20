#!/bin/bash
# build-core18c.sh: XeGfx core18c = core18b (03f3e350 = ~/hackintosh/src/gpu-core18b/tree18b-build) + 67-xegfx-core18c.patch.
# Builds only: no install, no KC, no sudo, no git.  Gate: core18b tree rebuilt must give 03f3e350; + 67 -> build twice, equal.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; TOOLS="$HERE/tools"
SRC=$HOME/hackintosh/src/gpu-core18b/tree18b-build
T=${T:-$HOME/hackintosh/src/gpu-core18c/tree18c-rebuild}
CORE18B=03f3e350bd7423926551ec8081e687e237ed09c2d298a81a42ea4e200dd11fc0
sha() { bash "$TOOLS/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"; rm -rf "$T/gpu/xegfx/out/obj" "$T/gpu/xegfx/out/XeGfx.kext"
g=$(sha); echo "gate (core18b): $g"; [ "$g" = "$CORE18B" ] || { echo "gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core18b-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch -d . < "$HERE/67-xegfx-core18c.patch")
a=$(sha); b=$(sha); echo "core18c: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in 'core18c refused %s from %s while suspended' 'core18c gpu-sleep-wake-20261220'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
diff <(nm -u "$T.core18b-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core18b" || echo "(undefined-symbol diff vs core18b above)"
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core18c/XeGfx.kext)"
