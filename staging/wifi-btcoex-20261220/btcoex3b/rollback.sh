#!/bin/zsh
# Rollback for btcoex3b (run by the user; OCBOOT mounted read-write).
#   zsh rollback.sh <installed-backup-dir>   put back what install.sh kext saved (both profiles)
#   zsh rollback.sh btcoex2                  put back the staged btcoex2 kext 12b7b3b2 (../btcoex2)
set -euo pipefail
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
sha() { shasum -a 256 "$1" | cut -c1-8; }
case "${1:?see header}" in
btcoex2) S=${0:A:h:h}/btcoex2/ForbiddenItlwm.kext
     [ "$(sha $S/Contents/MacOS/ForbiddenItlwm)" = 12b7b3b2 ] || { echo "btcoex2 staged kext missing/changed" >&2; exit 1; } ;;
*)   S= ;;
esac
for P in OC OCXE; do
  src=${S:-$1/$P/ForbiddenItlwm.kext}
  [ -d "$src" ] || { echo "no $src" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/ForbiddenItlwm.kext"; ditto "$src" "$EFI/$P/Kexts/ForbiddenItlwm.kext"
  echo "$P: $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)"; "$V" "$EFI/$P/config.plist" | tail -1
done
echo "Reboot to apply."
