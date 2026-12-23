#!/bin/bash
# ThinkBookHWPFix 1.2.3 -> 1.2.4 in EFI/OCXE only. No sudo. Takes effect at the next OCXE boot. Default behaviour is unchanged.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; K=ThinkBookHWPFix
OLD=d0c0f32b6ea53a46de74d778a25592faab40cb7699d8e18e65c771354a98d462
NEW=4d9054ec523206233d32525210b63f1a7a2a8a5fb6cb8b1a6cbd6126429a0e97
E=/Volumes/OCBOOT/EFI/OCXE; DST=$E/Kexts; VAL=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
sha() { shasum -a 256 "$1/Contents/MacOS/$K" | cut -d' ' -f1; }
[ -d "$DST/$K.kext" ] || { echo "no $DST/$K.kext (OCBOOT mounted?)"; exit 1; }
[ "$(sha "$HERE/kext/$K.kext")" = $NEW ] || { echo "staged kext sha mismatch"; exit 1; }
cur=$(sha "$DST/$K.kext")
[ "$cur" = $NEW ] && { echo "already installed"; exit 0; }
[ "$cur" = $OLD ] || { echo "installed kext is $cur, not the 1.2.3 this was built from: stopping"; exit 1; }
BK=$HOME/hackintosh/backups/cpu-perf-20261223-$(date +%Y%m%d-%H%M%S)
mkdir -p "$BK"; cp -R "$DST/$K.kext" "$BK/"; cp -p "$E/config.plist" "$BK/"
[ "$(sha "$BK/$K.kext")" = $OLD ] || { echo "backup check failed, nothing changed"; exit 1; }
echo "$BK" > "$HERE/.last-backup"
rm -rf "$DST/$K.kext"; cp -R "$HERE/kext/$K.kext" "$DST/"; sync
[ "$(sha "$DST/$K.kext")" = $NEW ] || { echo "copy failed: run rollback.sh"; exit 1; }
echo "installed 1.2.4, backup $BK"; "$VAL" "$E/config.plist" | tail -1
