#!/bin/bash
# build-core14.sh: XeGfx core14 = installed core13 (48f31909) + patches/60 (shmem pages in 16-page IOKit runs).
# Builds only: no install, no KC, no sudo, no git.  The core13 trees' objects were purged, so this compiles all
# 425 sources (tools/fullbuild.sh, same flags and prefix map as the per-file builds; ~30 s).
#   bash build-core14.sh   copy tree13 fresh -> full build must give 48f31909 (gate) -> patch 60 -> build twice
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC=$HOME/hackintosh/src/sleep-blank/tree13
T=${T:-$HOME/hackintosh/src/gemini-gpu/tree14-build}
CORE13=48f31909fbe59cec1996a27e4bc1c6bdf2678ee8fd902586daeaed9e268320b0
sha() { "$HERE/tools/fullbuild.sh" "$T" > "$T.log" 2>&1 || { tail -20 "$T.log"; echo "build failed" >&2; exit 1; }; sed -n 's/^sha: //p' "$T.log"; }
[ ! -e "$T" ] || { echo "$T exists; remove it or set T=" >&2; exit 1; }
cp -Rc "$SRC" "$T"
g=$(sha); echo "gate (core13): $g"; [ "$g" = "$CORE13" ] || { echo "gate failed" >&2; exit 1; }
(cd "$T" && patch -p1 -s --no-backup-if-mismatch < "$HERE/patches/60-xegfx-core-shmem-runs.patch")
a=$(sha); b=$(sha); echo "core14: $a / $b"; [ "$a" = "$b" ] || { echo "not reproducible" >&2; exit 1; }
B="$T/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx"
grep -aq 'xegfx_shmem_run' "$B" || { echo "marker check failed" >&2; exit 1; }
diff <(nm -u "$SRC/gpu/xegfx/out/XeGfx.kext/Contents/MacOS/XeGfx" | sort) <(nm -u "$B" | sort) || echo "(undefined-symbol diff vs core13 above)"
codesign -v "$T/gpu/xegfx/out/XeGfx.kext"
echo "built: $T/gpu/xegfx/out/XeGfx.kext (stage: ditto it to $HERE/core14/XeGfx.kext)"
