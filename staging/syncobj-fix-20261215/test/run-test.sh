#!/bin/bash
# run-test.sh [installed|staged] [loops]   (no sudo, no install)
#   installed (default): test the libdrm in /Library/GPUBundles/xemtl as it is
#   staged: the same tests with this stage's lib/libdrm.2.dylib preloaded by DYLD_LIBRARY_PATH (nothing installed)
# Pass = stalefd exit 0 AND every "EINVAL(not allocated)" count is 0 AND decloop decodes every loop.
# The kernel's "idr_remove: item N not allocated" line is capped at 8 per boot; destroycount.dylib counts the same
# event (SYNCOBJ_DESTROY -> EINVAL) in the test process without a cap.
set -u
HERE=$(cd "$(dirname "$0")" && pwd); MODE=${1:-installed}; LOOPS=${2:-40}
GB=/Library/GPUBundles/xemtl
if [ "$MODE" = staged ]; then
  T=$(mktemp -d); cp "$HERE/../lib/libdrm.2.dylib" "$T/"; export DYLD_LIBRARY_PATH=$T
  echo "libdrm under test: staged $(shasum -a 256 "$T/libdrm.2.dylib" | cut -c1-16)"
else
  echo "libdrm under test: installed $(shasum -a 256 $GB/libdrm.2.dylib | cut -c1-16)"
fi
INS="DYLD_INSERT_LIBRARIES=$HERE/destroycount.dylib"
OUT=$(mktemp)
fail=0
echo "== 1. stalefd (libdrm only, 20 DRM open/close cycles + same-open leak check)"
env "$INS" "$HERE/stalefd" 20 || fail=1
echo "== 2. decloop: $LOOPS x (HW HEVC VTDecompressionSession -> 3 frames -> invalidate = Vulkan decode device create/destroy)"
env "$INS" "$HERE/decloop" "$HERE/hevc-1080.mov" "$LOOPS" > "$OUT" 2>&1; rc=$?
grep -E "^Metal|^decloop|^destroycount" "$OUT"
[ $rc = 0 ] && grep -q "EINVAL(not allocated) 0," "$OUT" || fail=1
rm -f "$OUT"
echo "== result ($MODE): $([ $fail = 0 ] && echo PASS || echo FAIL)"
exit $fail
