#!/bin/zsh
# Rollback for wifi-btcoex-20261220 (run by the user; OCBOOT mounted read-write).
#   zsh rollback.sh <installed-backup-dir>   put back the kexts install.sh kext saved (both profiles)
#   zsh rollback.sh v5v                      put back the staged v5v kext 2bd6bd85 (usb/wifi-perf-20261216/v5v)
#   zsh rollback.sh btcoex1                  put back the staged btcoex1 kext caf8d0a1 (this kit's ForbiddenItlwm.kext)
set -euo pipefail
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
sha() { shasum -a 256 "$1" | cut -c1-8; }
case "${1:?see header}" in
v5v) S=/Users/bangmaple/hackintosh/usb/wifi-perf-20261216/v5v/ForbiddenItlwm.kext
     [ "$(sha $S/Contents/MacOS/ForbiddenItlwm)" = 2bd6bd85 ] || { echo "v5v staged kext missing/changed" >&2; exit 1; } ;;
btcoex1) S=${0:A:h}/ForbiddenItlwm.kext
     [ "$(sha $S/Contents/MacOS/ForbiddenItlwm)" = caf8d0a1 ] || { echo "btcoex1 staged kext missing/changed" >&2; exit 1; } ;;
*)   S= ;;
esac
for P in OC OCXE; do
  src=${S:-$1/$P/ForbiddenItlwm.kext}
  [ -d "$src" ] || { echo "no $src" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/ForbiddenItlwm.kext"; ditto "$src" "$EFI/$P/Kexts/ForbiddenItlwm.kext"
  echo "$P: $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)"; "$V" "$EFI/$P/config.plist" | tail -1
done
echo "Reboot to apply."
