#!/bin/bash
# build-core17.sh: XeGfx core17 = core16c (0561531a = ~/hackintosh/src/gpu-core16/tree16b) + patches/64-xegfx-core17.patch.
# Builds only: no install, no KC, no sudo, no git.  Copy tree16b -> rebuild, must give core16c 0561531a (gate) ->
# + 64 -> build twice, both must be equal.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/gpu-core16/tree16b
T=${T:-$HOME/hackintosh/src/gpu-core17/tree17-build}
CORE16C=0561531a20e13416569b5627ffb288a9e8ec756944985398820ddb2a93393918
sha() { bash "$HERE/tools/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"; rm -rf "$T/gpu/xegfx/out/obj" "$T/gpu/xegfx/out/XeGfx.kext"
g=$(sha); echo "gate (core16c): $g"; [ "$g" = "$CORE16C" ] || { echo "gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core16c-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/64-xegfx-core17.patch")
a=$(sha); b=$(sha); echo "core17: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in xegfx_shmem_pool xegfx_shmem_t 'core17 pool' 'core17 thread shadows' 'core17 gpu-kernel-core17'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
diff <(nm -u "$T.core16c-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core16c" ||
  echo "(undefined-symbol diff vs core16c above)"
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core17/XeGfx.kext)"
