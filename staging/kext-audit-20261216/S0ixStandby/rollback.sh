#!/bin/bash
# kext-audit-20261216 / S0ixStandby rollback. YOU run it; no sudo.
#   bash rollback.sh kext   S0ixStandby back to 7de4dae9 in OCXE (and removes -s0ixidleoff from OCXE boot-args)
#   bash rollback.sh app    restore the previous /Applications/S0ixStandby.app from the backup
# Faster, no file changes: boot without -s0ixidleoff (patch 05 is opt-in), or add -s0ixfasttimers (old 10 s timers),
# or pick the OC profile in the OpenCore picker (OC was never touched).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${S0IX_EFI:-/Volumes/OCBOOT/EFI}
P=OCXE
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=${S0IX_BK:-$HOME/hackintosh/backups/kext-audit-20261216/S0ixStandby}
OLD=7de4dae9a8446101e8ce09c03234115314edf7208110572920120bd935687185
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
case "${1:-}" in
kext)
  src="$BK/S0ixStandby-$P-7de4dae9.kext"; [ -d "$src" ] || src="$HOME/hackintosh/usb/s0ix-hint-20261216/S0ixStandby.kext"
  [ "$(sha "$src/Contents/MacOS/S0ixStandby")" = "$OLD" ] || { echo "no 7de4dae9 copy found" >&2; exit 1; }
  bash "$HERE/install.sh" idleoff off 2>/dev/null || true
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$src" "$EFI/$P/Kexts/S0ixStandby.kext"
  echo "S0ixStandby back to $(sha "$EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby" | cut -c1-8) in $P"
  "$OCV" "$EFI/$P/config.plist" | tail -1; echo "Reboot." ;;
app)
  b=$(ls -d "$BK"/S0ixStandby-app-before-*.app 2>/dev/null | tail -1); [ -n "$b" ] || { echo "no app backup" >&2; exit 1; }
  pkill -x S0ixStandbyApp || true; sleep 1
  rm -rf /Applications/S0ixStandby.app; ditto "$b" /Applications/S0ixStandby.app; open /Applications/S0ixStandby.app
  echo "app restored from $b" ;;
*) sed -n 2,6p "$0"; exit 1 ;;
esac
