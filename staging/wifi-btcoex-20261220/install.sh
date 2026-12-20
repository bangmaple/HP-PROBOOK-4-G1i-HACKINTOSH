#!/bin/zsh
# wifi-btcoex-20261220 installer (run by the user; OCBOOT must be mounted read-write; no sudo needed).
#   zsh install.sh status   read-only: installed ForbiddenItlwm sha in OC and OCXE, staged sha
#   zsh install.sh kext     back up the installed kext of both profiles, install the staged btcoex1 kext, ocvalidate
#   zsh install.sh kext2    same, with btcoex2 (btcoex2/ForbiddenItlwm.kext: btcoex1 + foreign-transmitter join fix)
# No boot-arg or config.plist change: itlaudit 0xea87 and itlnekovar=12 stay as they are.
# Rollback: zsh rollback.sh <installed-backup-dir printed by 'kext'/'kext2'>  (or: zsh rollback.sh btcoex1|v5v)
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=caf8d0a1c2c8adbbba0c7d137db6e8857c27be3663e99218fc68482f25de4da0
NAME=btcoex1
if [ "${1:-}" = kext2 ]; then K=$D/btcoex2/ForbiddenItlwm.kext; WANT=12b7b3b2e968d8467c87ad468102bd0be9fbda36c5e803a831ecd2799e275602; NAME=btcoex2; fi
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
TS=$(date +%Y%m%d-%H%M%S)
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }
case "${1:-status}" in
status)
  for P in $PROFILES; do
    echo "$P: installed $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm | cut -c1-8) (staged btcoex2 12b7b3b2, btcoex1 caf8d0a1, v5v 2bd6bd85)"
  done ;;
kext|kext2)
  BK=$D/installed-backup-$TS; mkdir -p $BK
  for P in $PROFILES; do
    E=$EFI/$P
    ditto "$E/Kexts/ForbiddenItlwm.kext" "$BK/$P/ForbiddenItlwm.kext"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext.new"; ditto "$K" "$E/Kexts/ForbiddenItlwm.kext.new"
    rm -rf "$E/Kexts/ForbiddenItlwm.kext"; mv "$E/Kexts/ForbiddenItlwm.kext.new" "$E/Kexts/ForbiddenItlwm.kext"
    got=$(sha $E/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)
    [ "$got" = "$WANT" ] || { echo "$P: copy verify FAILED ($got) - run: zsh $D/rollback.sh $BK" >&2; exit 1; }
    echo "$P: installed $NAME ${WANT:0:8} (old kext backed up in $BK/$P)"; "$V" "$E/config.plist" | tail -1
  done
  echo "Reboot to apply. Rollback: zsh $D/rollback.sh $BK" ;;
*) echo "usage: zsh install.sh status|kext|kext2" >&2; exit 2 ;;
esac
