#!/bin/zsh
# Rollback for btcoex3d-trace (run by the user; OCBOOT mounted read-write).
#   zsh rollback.sh <installed-backup-dir>   put back what install.sh kext saved (both profiles)
#   zsh rollback.sh btcoex3c                  put back the staged btcoex3c kext 347ad9f1 (usb/wifi-btcoex-20261220/btcoex3c)
set -euo pipefail
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
sha() { shasum -a 256 "$1" | cut -c1-8; }
case "${1:?see header}" in
btcoex3c) S=/Users/bangmaple/hackintosh/usb/wifi-btcoex-20261220/btcoex3c/ForbiddenItlwm.kext
     [ "$(sha $S/Contents/MacOS/ForbiddenItlwm)" = 347ad9f1 ] || { echo "btcoex3c staged kext missing/changed" >&2; exit 1; } ;;
*)   S= ;;
esac
for P in OC OCXE; do
  src=${S:-$1/$P/ForbiddenItlwm.kext}
  [ -d "$src" ] || { echo "no $src" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/ForbiddenItlwm.kext"; ditto "$src" "$EFI/$P/Kexts/ForbiddenItlwm.kext"
  echo "$P: $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)"; "$V" "$EFI/$P/config.plist" | tail -1
done
echo "Reboot to apply."
