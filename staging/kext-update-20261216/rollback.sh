#!/bin/bash
# Restore EFI/OCXE/Kexts + config.plist from a kext-update-20261216 backup (default: the most recent install).
#   bash rollback.sh                 # undo the last install
#   bash rollback.sh <backup dir>    # restore a specific backup (~/hackintosh/backups/kext-update-20261216-<ts>-<group>)
#   bash rollback.sh list            # list backups
# If OCXE no longer boots: power off, boot the default "OpenCore" entry (EFI/OC, untouched), then run this.
set -euo pipefail
BK_ROOT="${KU_TEST_BK:-$HOME/hackintosh/backups}"
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
if [ "${1:-}" = list ]; then ls -1d "$BK_ROOT"/kext-update-20261216-2* 2>/dev/null || echo "no backups"; exit 0; fi
BK="${1:-$(cat "$BK_ROOT/kext-update-20261216-LAST" 2>/dev/null || true)}"
[ -n "$BK" ] && [ -d "$BK/Kexts" ] && [ -f "$BK/config.plist" ] || { echo "ERROR: no usable backup ($BK)"; exit 1; }
EFI=$(cat "$BK/TARGET"); [ "$EFI" = /Volumes/OCBOOT/EFI/OCXE ] || [ -n "${KU_TEST_EFI:-}" ] || { echo "ERROR: unexpected target $EFI"; exit 1; }
(cd "$BK" && shasum -a 256 -c config.plist.sha256 --quiet) || { echo "ERROR: backup config.plist checksum mismatch"; exit 1; }
echo "Restoring $EFI from $BK (group $(cat "$BK/GROUP"))"
SAFE="$BK_ROOT/kext-update-20261216-prerollback-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$SAFE"; cp -p "$EFI/config.plist" "$SAFE/config.plist"; cp -Rp "$EFI/Kexts" "$SAFE/Kexts"
# in place (OCBOOT has only ~30 MB free: no full temp copy); only differing files are rewritten
rsync -a -c --delete "$BK/Kexts/" "$EFI/Kexts/"
diff -rq "$BK/Kexts" "$EFI/Kexts" >/dev/null || { echo "ERROR: Kexts differ from backup after restore"; exit 1; }
cp -p "$BK/config.plist" "$EFI/config.plist"
echo "(state before rollback saved in $SAFE)"
"$OCV" "$EFI/config.plist" | tail -1
echo "Rolled back. Reboot into OCXE to use the restored kexts."
