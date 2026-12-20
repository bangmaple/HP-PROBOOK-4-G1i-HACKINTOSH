#!/bin/bash
# Replace /Library/GPUBundles/xemtl/libxemtl_translate.dylib with the nvpick build.
# Run by the user: sudo ./install-translator.sh [--clear-cache]
# Refuses unless the installed file is the known original (sha256 02103d12...).
set -euo pipefail
ORIG_SHA=02103d128613
HERE="$(cd "$(dirname "$0")" && pwd)"
DST=/Library/GPUBundles/xemtl/libxemtl_translate.dylib
NEW="$HERE/libxemtl_translate.dylib"
BAK_DIR=/var/db/xemtl-translator-backup
BAK="$BAK_DIR/libxemtl_translate.dylib.02103d12"
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ -f "$NEW" ] || { echo "missing $NEW"; exit 1; }
want=$(grep ' libxemtl_translate.dylib$' "$HERE/SHA256SUMS" | cut -d' ' -f1)
[ "$(shasum -a 256 "$NEW" | cut -d' ' -f1)" = "$want" ] || { echo "staged dylib does not match SHA256SUMS"; exit 1; }
cur=$(shasum -a 256 "$DST" | cut -c1-12)
[ "$cur" = "$ORIG_SHA" ] || { echo "installed sha is $cur, expected $ORIG_SHA: refusing (already installed or a different build)"; exit 1; }
mkdir -p "$BAK_DIR"; cp -p "$DST" "$BAK"
[ "$(shasum -a 256 "$BAK" | cut -c1-12)" = "$ORIG_SHA" ] || { echo "backup verify failed"; exit 1; }
install -m 755 -o root -g wheel "$NEW" "$DST.new" && mv -f "$DST.new" "$DST"
codesign -v "$DST" 2>&1 | head -1 || true
# The driver keys xemtl/spvcache on the translator sha, so the new dylib starts with a cold cache
# by itself. --clear-cache also deletes the old-sha entries to reclaim disk (rollback then recompiles).
if [ "${1:-}" = "--clear-cache" ] && [ -d /Library/GPUBundles/xemtl/spvcache ]; then
  find /Library/GPUBundles/xemtl/spvcache -type f -name "*sha256-${ORIG_SHA}*" -delete
fi
echo "installed. backup: $BAK . Restart the apps using Metal (or reboot) so the dylib is reloaded. Roll back: sudo $HERE/rollback-translator.sh"
