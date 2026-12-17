#!/bin/zsh
# Rollback for wifi-perf-20261216 (run by the user).
#   zsh rollback.sh <installed-backup-dir>   put back the kexts install.sh kext saved (both profiles)
#   zsh rollback.sh awdl49                   put back the staged awdl49 kext 9d6d4918 (usb/forbiddenitlwm-awdl49)
#   zsh rollback.sh config <timestamp>       restore ~/hackintosh/backups/config-{OC,OCXE}-wifiperf-*-<timestamp>.plist
# Quicker, no file change: add itlaudit=0 to boot-args (zsh install.sh audit 0) = awdl49 behaviour with this kext; zsh install.sh awdlwin on = stage 70 windows back.
set -euo pipefail
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
B=${BACKUP_DIR:-/Users/bangmaple/hackintosh/backups}
sha() { shasum -a 256 "$1" | cut -c1-8; }
case "${1:?see header}" in
awdl49)
  S=/Users/bangmaple/hackintosh/usb/forbiddenitlwm-awdl49/ForbiddenItlwm.kext
  [ "$(sha $S/Contents/MacOS/ForbiddenItlwm)" = 9d6d4918 ] || { echo "awdl49 staged kext missing/changed" >&2; exit 1; }
  for P in OC OCXE; do
    rm -rf "$EFI/$P/Kexts/ForbiddenItlwm.kext"; ditto "$S" "$EFI/$P/Kexts/ForbiddenItlwm.kext"
    echo "$P: $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)"; "$V" "$EFI/$P/config.plist" | tail -1
  done ;;
config)
  T=${2:?timestamp}
  for P in OC OCXE; do
    f=( $B/config-$P-wifiperf-*-$T.plist(N) )
    [ ${#f} -eq 1 ] || { echo "$P: need exactly one backup for $T, found ${#f}" >&2; exit 1; }
    cp "$f[1]" "$EFI/$P/config.plist"; echo "$P: restored $f[1]"; "$V" "$EFI/$P/config.plist" | tail -1
  done ;;
*)
  BK=$1
  for P in OC OCXE; do
    [ -d "$BK/$P/ForbiddenItlwm.kext" ] || { echo "no $BK/$P/ForbiddenItlwm.kext" >&2; exit 1; }
    rm -rf "$EFI/$P/Kexts/ForbiddenItlwm.kext"; ditto "$BK/$P/ForbiddenItlwm.kext" "$EFI/$P/Kexts/ForbiddenItlwm.kext"
    echo "$P: $(sha $EFI/$P/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm)"; "$V" "$EFI/$P/config.plist" | tail -1
  done ;;
esac
echo "Reboot to apply."
