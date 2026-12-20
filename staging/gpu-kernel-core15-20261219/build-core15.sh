#!/bin/bash
# build-core15.sh: XeGfx core15 = core14 (e0bd6aaf = core13 48f31909 + patch 60) + patches/61-xegfx-core15.patch.
# Builds only: no install, no KC, no sudo, no git.  Full builds (all 425 sources, ~30-60 s each):
#   copy ~/hackintosh/src/sleep-blank/tree13 -> + patch 60 -> must give core14 e0bd6aaf (gate) -> + patch 61 -> twice
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/sleep-blank/tree13
P60=$HOME/hackintosh/usb/gemini-gpu-20261219/patches/60-xegfx-core-shmem-runs.patch
T=${T:-$HOME/hackintosh/src/gpu-core15/tree15-build}
CORE14=e0bd6aaf16c76d75c8eff21cabb6a6dd25d1c19ebb95889efc00e98dbc7cf8b2
sha() { "$HERE/tools/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$P60")
g=$(sha); echo "gate (core14): $g"; [ "$g" = "$CORE14" ] || { echo "gate failed" >&2; exit 1; }
cp "$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" "$T.core14-XeGfx"
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/61-xegfx-core15.patch")
a=$(sha); b=$(sha); echo "core15: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
for m in xegfx_surf_sync xegfx_cond_resched xegfx_shmem_zcheck xegfx_shmem_t 'core15 gpu-kernel-core15'; do
  grep -aq "$m" "$B" || { echo "marker check failed: $m" >&2; exit 1; }
done
diff <(nm -u "$T.core14-XeGfx" | sort) <(nm -u "$B" | sort) && echo "undefined symbols identical to core14" ||
  echo "(undefined-symbol diff vs core14 above)"
nm -u "$B" | grep -iE 'rendezvous|mp_cpus_call' && { echo "cross-CPU call import found" >&2; exit 1; } || echo "no all-CPU rendezvous imports"
grep -E '^(link|kpi|shadow) check' "$T/gpu/xegfx/out/link-last.txt"
plutil -p "$T/gpu/xegfx/out/XeGfx.kext/Contents/Info.plist" | grep CFBundleVersion
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core15/XeGfx.kext)"
