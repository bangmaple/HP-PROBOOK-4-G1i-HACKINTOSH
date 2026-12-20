#!/bin/zsh
# ForbiddenItlwm 0.7.1 umac-ab installer, run by the user; OCBOOT mounted read-write; no sudo; no boot-arg change.
#   zsh install.sh status   read-only: installed sha in OC and OCXE vs staged
#   zsh install.sh kext     refuse unless BOTH profiles hold one of: 45ac2e3f
#                           back up to ~/hackintosh/backups, install, ocvalidate each config
# Rollback: zsh rollback.sh <backup dir printed here>
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=161df7dd335810c7026ba0d276414f2cdb98cebbf92a7b30ac2bc445ef873a6f
ALLOWED=(45ac2e3f)
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
TS=$(date +%Y%m%d-%H%M%S)
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }
case "${1:-status}" in
status)
  for P in $PROFILES; do
    echo "$P: installed $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8) (staged umac-ab ${WANT:0:8}; replaces: ${ALLOWED[*]})"
  done ;;
kext)
  for P in $PROFILES; do
    cur=$(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8)
    (( ${ALLOWED[(Ie)$cur]} )) || { echo "$P holds $cur, not one of ${ALLOWED[*]} - nothing done" >&2; exit 1; }
  done
  BK=/Users/bangmaple/hackintosh/backups/wifi-umac-ab-$TS; mkdir -p $BK
  for P in $PROFILES; do
    E=$EFI/$P
    ditto "$E/Kexts/ForbiddenItlwm.kext" "$BK/$P/ForbiddenItlwm.kext"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
    got=$(sha $E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)
    [ "$got" = "$WANT" ] || { echo "$P: copy verify FAILED ($got) - run: zsh $D/rollback.sh $BK" >&2; exit 1; }
    echo "$P: installed umac-ab ${WANT:0:8} (old kext backed up in $BK/$P)"; "$V" "$E/config.plist" | tail -1
  done
  echo "Reboot to apply. Rollback: zsh $D/rollback.sh $BK" ;;
*) echo "usage: zsh install.sh status|kext" >&2; exit 2 ;;
esac
