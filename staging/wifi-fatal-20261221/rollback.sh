#!/bin/zsh
# Rollback (run by the user; OCBOOT read-write): zsh rollback.sh <backup dir printed by install.sh kext>
set -euo pipefail
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
sha() { shasum -a 256 "$1" | cut -c1-8; }
for P in OC OCXE; do
  src=${1:?usage: zsh rollback.sh <backup dir>}/$P/ForbiddenItlwm.kext
  [ -d "$src" ] || { echo "no $src" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/ForbiddenItlwm.kext"; ditto "$src" "$EFI/$P/Kexts/ForbiddenItlwm.kext"
  echo "$P: $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)"; "$V" "$EFI/$P/config.plist" | tail -1
done
echo "Reboot to apply."
