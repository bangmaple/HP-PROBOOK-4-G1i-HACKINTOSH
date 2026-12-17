#!/bin/zsh
# HPECWake 1.2.2 (user runs; no sudo). OCXE only. HPECWake is already in Kernel/Add, so config.plist is not changed.
#   zsh install.sh status | install
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); P=${PROFILE:-OCXE}; EFI=/Volumes/OCBOOT/EFI/$P; K=$EFI/Kexts/HPECWake.kext
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
NEW=13fd7551827fb107dd0147ede5910f6387e778aa5035e06a709d1cf118b9c5a3; OLD=8724c44bb3801441971fb8ac8cb9a33dc76714c47fb1d3338c6687090af32941
sha() { shasum -a 256 "$1" | cut -c1-64; }
[ "$(sha $HERE/HPECWake.kext/Contents/MacOS/HPECWake)" = "$NEW" ] || { echo "staged kext sha mismatch"; exit 1; }
case "${1:-status}" in
status) echo "$P HPECWake $(sha $K/Contents/MacOS/HPECWake | cut -c1-8) (1.2.1 = ${OLD:0:8}, staged 1.2.2 = ${NEW:0:8})"
        echo "live: $(sysctl -n debug.hpecwake.status 2>/dev/null | cut -c1-200)" ;;
install)
  cur=$(sha $K/Contents/MacOS/HPECWake); [ "$cur" = "$NEW" ] && { echo "already 1.2.2"; exit 0; }
  [ "$cur" = "$OLD" ] || echo "note: installed ${cur:0:8} is not 1.2.1; backing it up anyway"
  B=$HERE/installed-backup-$P-$(date +%Y%m%d-%H%M%S); mkdir -p "$B"; ditto "$K" "$B/HPECWake.kext"
  rm -rf "$K"; ditto "$HERE/HPECWake.kext" "$K"
  echo "installed $(sha $K/Contents/MacOS/HPECWake | cut -c1-8) into $P (backup $B)"; "$OCV" "$EFI/config.plist" | tail -1 ;;
*) sed -n '2,3p' "$0"; exit 2 ;;
esac
