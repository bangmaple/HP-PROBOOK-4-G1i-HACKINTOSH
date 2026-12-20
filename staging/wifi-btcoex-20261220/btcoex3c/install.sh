#!/bin/zsh
# btcoex3c (ForbiddenItlwm 0.7.1) installer, run by the user; OCBOOT mounted read-write; no sudo.
#   zsh install.sh status   read-only: installed sha in OC and OCXE vs staged
#   zsh install.sh kext     refuse unless both profiles hold btcoex2 (12b7b3b2), btcoex3 (ce18d855) or btcoex3b (de5c1b1c);
#                           back up, install btcoex3c, ocvalidate each config
# No boot-arg or config.plist change. Rollback: zsh rollback.sh <backup dir printed here>  or  zsh rollback.sh btcoex2
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=347ad9f10f49a145a81f4e9c7b3ab696c44be0d7cd518afad430a3135605ec55
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
TS=$(date +%Y%m%d-%H%M%S)
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }
case "${1:-status}" in
status)
  for P in $PROFILES; do
    echo "$P: installed $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8) (staged btcoex3c ${WANT:0:8}; allowed to replace: 12b7b3b2, ce18d855, de5c1b1c)"
  done ;;
kext)
  for P in $PROFILES; do
    cur=$(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8)
    case "$cur" in 12b7b3b2|ce18d855|de5c1b1c) ;; *) echo "$P holds $cur, not 12b7b3b2/ce18d855/de5c1b1c - nothing done" >&2; exit 1 ;; esac
  done
  BK=$D/installed-backup-$TS; mkdir -p $BK
  for P in $PROFILES; do
    E=$EFI/$P
    ditto "$E/Kexts/ForbiddenItlwm.kext" "$BK/$P/ForbiddenItlwm.kext"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
    got=$(sha $E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)
    [ "$got" = "$WANT" ] || { echo "$P: copy verify FAILED ($got) - run: zsh $D/rollback.sh $BK" >&2; exit 1; }
    echo "$P: installed btcoex3c ${WANT:0:8} (old kext backed up in $BK/$P)"; "$V" "$E/config.plist" | tail -1
  done
  echo "Reboot to apply. Rollback: zsh $D/rollback.sh $BK" ;;
*) echo "usage: zsh install.sh status|kext" >&2; exit 2 ;;
esac
