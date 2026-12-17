#!/usr/bin/env bash
# Replace SMCBatteryManager.kext (upstream 1.3.9, sha 791d8101…) with the HP build 1.3.10d5 (CBIS persist + BDVT/VAC-T + power keys + adapter V/I + opt-in charge control) in EFI/OC + EFI/OCXE.
# Run by the USER. config.plist is not changed (Kernel->Add entry SMCBatteryManager.kext already enabled).
#   bash install.sh [--dry-run]        Undo: bash rollback.sh <backupdir printed below>
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); EFI=${EFI:-/Volumes/OCBOOT/EFI}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
DRY=0; [ "${1:-}" = --dry-run ] && DRY=1
[ "$(id -u)" -ne 0 ] || { echo "run as your user, not root" >&2; exit 1; }
( cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet ) || { echo "staged files do not match SHA256SUMS" >&2; exit 1; }
BK=$HOME/hackintosh/backups/smcbm-hp-$(date +%Y%m%d-%H%M%S)
for P in OC OCXE; do
  K=$EFI/$P/Kexts/SMCBatteryManager.kext
  [ -d "$K" ] || { echo "$P: $K missing" >&2; exit 1; }
  echo "$P: current $(shasum -a 256 "$K/Contents/MacOS/SMCBatteryManager" | cut -c1-12) -> backup $BK/$P/, install 1.3.10d5"
  [ $DRY = 1 ] && continue
  mkdir -p "$BK/$P"; cp -R "$K" "$BK/$P/"
  rm -rf "$K"; cp -R "$HERE/SMCBatteryManager.kext" "$K"
  "$OCV" "$EFI/$P/config.plist" | tail -1
done
[ $DRY = 1 ] && echo "(dry run)" || echo "Done. Backup: $BK. Reboot, then: zsh $HERE/verify.sh"
