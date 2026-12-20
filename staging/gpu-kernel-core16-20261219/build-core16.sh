#!/bin/bash
# build-core16.sh: XeGfx core16 = core15 (ac64dc48 = tree13 + patch 60 + patch 61) + patches/62-xegfx-core16.patch.
# Builds only: no install, no KC, no sudo, no git.  Full builds (all 425 sources, ~1 min each):
#   copy ~/hackintosh/src/sleep-blank/tree13 -> + 60 + 61 -> must give core15 ac64dc48 (gate) -> + 62 -> twice
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/sleep-blank/tree13
P60=$HOME/hackintosh/usb/gemini-gpu-20261219/patches/60-xegfx-core-shmem-runs.patch
P61=$HOME/hackintosh/usb/gpu-kernel-core15-20261219/patches/61-xegfx-core15.patch
T=${T:-$HOME/hackintosh/src/gpu-core16/tree16-build}
CORE15=ac64dc482cf13e0a5082822c889fcc7b331198651817e1d4ed92211594024283
sha() { "$HERE/tools/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$P60" && patch -p1 -s --no-backup-if-mismatch < "$P61")
g=$(sha); echo "gate (core15): $g"; [ "$g" = "$CORE15" ] || { echo "gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core15-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/62-xegfx-core16.patch")
a=$(sha); b=$(sha); echo "core16: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in xegfx_surf_sync xegfx_cond_resched xegfx_shmem_zcheck xegfx_shmem_t xegfx_shmem_contig xegfx_shmem_memset \
    'physical pieces' 'core16 gpu-kernel-core16'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
diff <(nm -u "$T.core15-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core15" ||
  echo "(undefined-symbol diff vs core15 above)"
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core16/XeGfx.kext)"
