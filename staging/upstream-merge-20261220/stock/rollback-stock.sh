#!/bin/bash
# Undo one install-stock.sh run: restore the replaced bundle + config.plist from its backup.
#   bash rollback-stock.sh                 # undo the last install
#   bash rollback-stock.sh <backup dir>    # ~/hackintosh/backups/stock-20261220-<ts>-<kext>-<profile>
#   bash rollback-stock.sh list
# If the changed profile no longer boots: pick the other OpenCore entry (OC <-> OCXE) in the picker, then run this.
set -euo pipefail
BK_ROOT="${ST_TEST_BK:-$HOME/hackintosh/backups}"
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
if [ "${1:-}" = list ]; then ls -1d "$BK_ROOT"/stock-20261220-2* 2>/dev/null || echo "no backups"; exit 0; fi
BK="${1:-$(cat "$BK_ROOT/stock-20261220-LAST" 2>/dev/null || true)}"
[ -n "$BK" ] && [ -f "$BK/KEXT" ] && [ -f "$BK/config.plist" ] || { echo "ERROR: no usable backup ($BK)"; exit 1; }
K=$(cat "$BK/KEXT"); EFI=$(cat "$BK/TARGET")
case "$EFI" in /Volumes/OCBOOT/EFI/OC|/Volumes/OCBOOT/EFI/OCXE) ;; *) [ -n "${ST_TEST_BK:-}" ] || { echo "ERROR: unexpected target $EFI"; exit 1; } ;; esac
(cd "$BK" && shasum -a 256 -c backup.sha256 --quiet) || { echo "ERROR: backup checksum mismatch"; exit 1; }
echo "Restoring $K.kext + config.plist in $EFI from $BK"
rm -rf "$EFI/Kexts/$K.kext"; cp -Rp "$BK/$K.kext" "$EFI/Kexts/$K.kext"
cp -p "$BK/config.plist" "$EFI/config.plist"
diff -rq "$BK/$K.kext" "$EFI/Kexts/$K.kext" >/dev/null || { echo "ERROR: bundle differs from backup after restore"; exit 1; }
"$OCV" "$EFI/config.plist" | tail -1
echo "Rolled back. Reboot to use the restored kext."
