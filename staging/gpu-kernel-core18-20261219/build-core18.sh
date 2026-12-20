#!/bin/bash
# build-core18.sh: XeGfx core18 = core17 (e280bd2b = ~/hackintosh/src/gpu-core17/tree17) + patches/65-xegfx-core18.patch.
# Builds only: no install, no KC, no sudo, no git.  Copy tree17 -> rebuild, must give core17 e280bd2b (gate) ->
# + 65 -> build twice, both must be equal.  Also runs tools/poolsim (the pool policy, userspace).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/gpu-core17/tree17
T=${T:-$HOME/hackintosh/src/gpu-core18/tree18-build}
CORE17=e280bd2b234f33dafacbc272f14e5a76cd8cf87dd3c97c0ad88a2c940efd3b13
sha() { bash "$HERE/tools/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"; rm -rf "$T/gpu/xegfx/out/obj" "$T/gpu/xegfx/out/XeGfx.kext"
g=$(sha); echo "gate (core17): $g"; [ "$g" = "$CORE17" ] || { echo "gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core17-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/65-xegfx-core18.patch")
cc -O2 -Wall -I"$T/gpu/xegfx/shim/include" -o "$T.poolsim" "$HERE/tools/poolsim.c" && "$T.poolsim"
a=$(sha); b=$(sha); echo "core18: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in xegfx_shmem_pool_policy kern.memorystatus_vm_pressure_level 'core18 pool policy' 'core18 gpu-kernel-core18'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
diff <(nm -u "$T.core17-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core17" ||
  echo "(undefined-symbol diff vs core17 above)"
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core18/XeGfx.kext)"
