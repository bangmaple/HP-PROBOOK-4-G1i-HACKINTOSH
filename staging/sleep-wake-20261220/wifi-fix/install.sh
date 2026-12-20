#!/bin/zsh
# btcoex3d-trace (ForbiddenItlwm 0.7.1) installer, run by the user; OCBOOT mounted read-write; no sudo.
#   zsh install.sh status   read-only: installed sha in OC and OCXE vs staged
#   zsh install.sh kext     refuse unless both profiles hold btcoex3c (347ad9f1);
#                           back up to ~/hackintosh/backups, install btcoex3d-trace, ocvalidate each config
# No boot-arg or config.plist change. Rollback: zsh rollback.sh <backup dir printed here>  or  zsh rollback.sh btcoex3c
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=45ac2e3f333cef3cfbcac2092e9393fd534b40bf01643e77f59576ada6c761b9
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
TS=$(date +%Y%m%d-%H%M%S)
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }
case "${1:-status}" in
status)
  for P in $PROFILES; do
    echo "$P: installed $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8) (staged btcoex3d-trace ${WANT:0:8}; allowed to replace: 347ad9f1)"
  done ;;
kext)
  for P in $PROFILES; do
    cur=$(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8)
    case "$cur" in 347ad9f1) ;; *) echo "$P holds $cur, not 347ad9f1 - nothing done" >&2; exit 1 ;; esac
  done
  BK=/Users/bangmaple/hackintosh/backups/wifi-btcoex3d-trace-$TS; mkdir -p $BK
  for P in $PROFILES; do
    E=$EFI/$P
    ditto "$E/Kexts/ForbiddenItlwm.kext" "$BK/$P/ForbiddenItlwm.kext"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
    got=$(sha $E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)
    [ "$got" = "$WANT" ] || { echo "$P: copy verify FAILED ($got) - run: zsh $D/rollback.sh $BK" >&2; exit 1; }
    echo "$P: installed btcoex3d-trace ${WANT:0:8} (old kext backed up in $BK/$P)"; "$V" "$E/config.plist" | tail -1
  done
  echo "Reboot to apply. Rollback: zsh $D/rollback.sh $BK" ;;
*) echo "usage: zsh install.sh status|kext" >&2; exit 2 ;;
esac
