#!/bin/bash
# ForbiddenItlwm 0.7.16 (wifi-next). Usage: install.sh status | wifi | rollback
# Swaps one kext in the OCXE profile. Does not edit config.plist. Takes effect at the next boot.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
P=${UM_EFI:-/Volumes/OCBOOT/EFI}/OCXE
BK=${UM_BK:-$HOME/hackintosh/backups/wifi-next-20261223}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
K=ForbiddenItlwm.kext
NEW=f445bc32822d576c368f2f438c7bbc0664275f51964b88267763bfc8de7db353
OLD=8f6465984b111045efe72f76abf1675cbc13276be6f2c3e05afbc9d48447a342
sha() { shasum -a 256 "$1/Contents/MacOS/ForbiddenItlwm" | cut -d' ' -f1; }
die() { echo "ERROR: $*" >&2; exit 1; }
put() { # source kext, expected sha
  local d="$P/Kexts/$K" n="$P/.wn-new" o="$P/.wn-old"
  [ ! -e "$o" ] || die "$o is left over from an interrupted run; check it first"
  rm -rf "$n"; cp -RX "$1" "$n"
  [ "$(sha "$n")" = "$2" ] || { rm -rf "$n"; die "copy does not match, nothing changed"; }
  mv "$d" "$o"
  mv "$n" "$d" || { mv "$o" "$d"; die "swap failed, old kext restored"; }
  rm -rf "$o"; sync
}
[ -d "$P/Kexts/$K" ] || die "$P/Kexts/$K not found (is OCBOOT mounted?)"
cur=$(sha "$P/Kexts/$K")
case "${1:-status}" in
  status) ;;
  wifi)
    [ "$(sha "$HERE/kexts/$K")" = "$NEW" ] || die "staged kext has the wrong hash"
    if [ "$cur" = "$NEW" ]; then echo "already installed"; else
      [ "$cur" = "$OLD" ] || die "installed kext is ${cur:0:12}, expected ${OLD:0:12}; not touching it"
      if [ ! -d "$BK/$K" ]; then mkdir -p "$BK"; cp -RX "$P/Kexts/$K" "$BK/$K"; fi
      [ "$(sha "$BK/$K")" = "$OLD" ] || die "backup does not match"
      put "$HERE/kexts/$K" "$NEW"; echo "installed 0.7.16; reboot to use it"
    fi ;;
  rollback)
    if [ "$cur" = "$OLD" ]; then echo "0.7.15 is already in place"; else
      [ "$cur" = "$NEW" ] || die "installed kext is ${cur:0:12}, not this kit's; not touching it"
      [ -d "$BK/$K" ] && [ "$(sha "$BK/$K")" = "$OLD" ] || die "no valid backup in $BK"
      put "$BK/$K" "$OLD"; echo "rolled back to 0.7.15; reboot to use it"
    fi ;;
  *) die "usage: $0 status|wifi|rollback" ;;
esac
cur=$(sha "$P/Kexts/$K")
case "$cur" in "$NEW") v="0.7.16 (this kit)";; "$OLD") v=0.7.15;; *) v=unknown;; esac
echo "OCXE ForbiddenItlwm: ${cur:0:12} $v"
if [ -x "$OCV" ]; then "$OCV" "$P/config.plist" | tail -1; fi
