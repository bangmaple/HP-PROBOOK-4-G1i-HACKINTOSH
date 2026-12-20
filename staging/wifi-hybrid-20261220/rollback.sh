#!/bin/zsh
# Rollback for wifi-hybrid-20261220 (user runs it; OCBOOT mounted read-write).
#   zsh rollback.sh <backup-dir printed by install.sh>   put back kext AND config.plist of both profiles
#   zsh rollback.sh bootarg                              only itlaudit 0x1ea87 -> 0xea87 (same as install.sh disable)
set -euo pipefail
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
sha() { shasum -a 256 "$1" | cut -c1-8; }
if [ "${1:?see header}" = bootarg ]; then exec zsh ${0:A:h}/install.sh disable; fi
B=$1
for P in OC OCXE; do
  [ -d "$B/$P/ForbiddenItlwm.kext" ] && [ -f "$B/config-$P.plist" ] || { echo "no backup for $P in $B" >&2; exit 1; }
  rm -rf $EFI/$P/Kexts/ForbiddenItlwm.kext; ditto $B/$P/ForbiddenItlwm.kext $EFI/$P/Kexts/ForbiddenItlwm.kext
  cp $B/config-$P.plist $EFI/$P/config.plist
  echo "$P: kext $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)"; "$V" $EFI/$P/config.plist | tail -1
done
echo "Reboot to apply."
