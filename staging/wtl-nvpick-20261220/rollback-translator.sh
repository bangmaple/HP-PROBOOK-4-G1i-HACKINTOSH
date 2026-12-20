#!/bin/bash
# Restore the original translator dylib (sha 02103d12...). Run: sudo ./rollback-translator.sh
set -euo pipefail
ORIG_SHA=02103d128613
DST=/Library/GPUBundles/xemtl/libxemtl_translate.dylib
BAK=/var/db/xemtl-translator-backup/libxemtl_translate.dylib.02103d12
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ -f "$BAK" ] || { echo "no backup at $BAK"; exit 1; }
[ "$(shasum -a 256 "$BAK" | cut -c1-12)" = "$ORIG_SHA" ] || { echo "backup is not the original"; exit 1; }
install -m 755 -o root -g wheel "$BAK" "$DST.new" && mv -f "$DST.new" "$DST"
find /Library/GPUBundles/xemtl/spvcache -type f -not -name "*sha256-${ORIG_SHA}*" -name '*.spv' -delete 2>/dev/null || true
echo "restored $(shasum -a 256 "$DST" | cut -c1-12). Restart Metal apps or reboot."
