#!/bin/zsh
# Reproducible build of ThinkBookHWPFix 1.2.1-hp: gate on the unmodified 1.2.0 source (must give the installed
# dbb9ff0a), apply patches/01..03, build, compare with the staged binary. Writes only under $OUT (default: a temp dir).
#   zsh build-kext.sh [base-dir]   base-dir default ~/hackintosh/src/core-monitor-perf/hwpfix-1.2.0
set -euo pipefail
HERE=${0:A:h}; BASE=${1:-$HOME/hackintosh/src/core-monitor-perf/hwpfix-1.2.0}
OUT=${OUT:-$(mktemp -d "${TMPDIR:-/tmp}/hwpfix121.XXXXXX")}
export SOURCE_DATE_EPOCH=$(date -j -f '%Y-%m-%d %H:%M:%S' '2026-12-16 12:00:00' +%s)
export MAC_KERNEL_SDK=${MAC_KERNEL_SDK:-$HOME/hackintosh/src/S0ixStandby/MacKernelSDK}
export LILU_DIR=${LILU_DIR:-$HOME/hackintosh/src/S0ixStandby/Lilu/Lilu}
B120=dbb9ff0a0916b797ab2b8af3a06d0cbd320e097da4cd045932b971328fe53122
B121=86d2adbd8a9f9478b52c6997fb2402b8394bff2c529800e02f2c719b06dbab7b
bin() { shasum -a 256 "$1/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix" | cut -c1-64; }
mkdir -p "$OUT/base" "$OUT/src"
cp "$BASE"/{ThinkBookHWPFix.cpp,build.sh,Info.plist} "$OUT/base/"
OUT_DIR=$OUT/out120 bash "$OUT/base/build.sh" >/dev/null
[ "$(bin $OUT/out120)" = "$B120" ] || { echo "GATE FAILED: 1.2.0 rebuild $(bin $OUT/out120)"; exit 1; }
echo "gate ok: 1.2.0 rebuild = ${B120:0:8}"
cp "$OUT"/base/* "$OUT/src/"
( cd "$OUT/src" && for p in "$HERE"/patches/0*.patch; do patch -p1 -s < "$p"; echo "applied ${p:t}"; done )
OUT_DIR=$OUT/out121 bash "$OUT/src/build.sh" >/dev/null
h=$(bin $OUT/out121)
echo "1.2.1: $h"
[ "$h" = "$B121" ] && echo "matches staged ${B121:0:8}" || { echo "MISMATCH vs staged ${B121:0:8}"; exit 1; }
nm -u "$OUT/out120/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix" > "$OUT/nm120.txt"
nm -u "$OUT/out121/ThinkBookHWPFix.kext/Contents/MacOS/ThinkBookHWPFix" > "$OUT/nm121.txt"
diff -q "$OUT/nm120.txt" "$OUT/nm121.txt" >/dev/null && echo "nm -u: no new imports ($(wc -l < $OUT/nm121.txt) symbols)" || diff "$OUT/nm120.txt" "$OUT/nm121.txt"
echo "output: $OUT"
