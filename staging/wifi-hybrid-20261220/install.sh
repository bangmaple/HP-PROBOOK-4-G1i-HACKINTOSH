#!/bin/zsh
# wifi-hybrid-20261220 installer (run by the user; OCBOOT mounted read-write; no sudo needed).
#   zsh install.sh status    read-only: installed kext sha and itlaudit in OC and OCXE
#   zsh install.sh kext      kext only (itlaudit stays 0xea87: hybrid bit off, behaves exactly as 45ac2e3f / var 12)
#   zsh install.sh enable    kext + itlaudit 0xea87 -> 0x1ea87 (bit 0x10000) in both config.plist; no other boot-arg change
#   zsh install.sh disable   itlaudit back to 0xea87 (kext stays); same as rollback.sh bootarg
# Refuses unless OC and OCXE both hold 45ac2e3f (or this hybrid kext). Backups in ~/hackintosh/backups.
set -euo pipefail
D=${0:A:h}
EFI=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
K=$D/ForbiddenItlwm.kext
WANT=0d1ec24cb9dc29d3a63b4323ac15fe1bbd0137891fcc346d106df410e4c9f605
BASE=45ac2e3f
V=${OCVALIDATE:-/Users/bangmaple/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
PB=/usr/libexec/PlistBuddy
BA=:NVRAM:Add:7C436110-AB2A-4BBB-A880-FE41995C9F82:boot-args
TS=$(date +%Y%m%d-%H%M%S)
BK=$HOME/hackintosh/backups/wifi-hybrid-$TS
PROFILES=(OC OCXE)
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
bin() { echo $EFI/$1/Kexts/ForbiddenItlwm.kext/Contents/MacOS/ForbiddenItlwm; }
bargs() { $PB -c "Print $BA" $EFI/$1/config.plist | tr -d '\n'; }
setaudit() {   # $1 profile, $2 from, $3 to
  local P=$1 cur=$(bargs $1) new
  [[ $cur == *"itlaudit=$2 "* || $cur == *"itlaudit=$2" ]] || { echo "$P: itlaudit=$2 not in boot-args (no change)" >&2; return 1; }
  new=${cur/itlaudit=$2/itlaudit=$3}
  (( ${#new} <= 1023 )) || { echo "$P: boot-args would be ${#new} B" >&2; return 1; }
  $PB -c "Set $BA $new" $EFI/$P/config.plist; echo "$P: itlaudit $2 -> $3 (boot-args ${#new} B)"; "$V" $EFI/$P/config.plist | tail -1
}
[ "$(sha $K/Contents/MacOS/ForbiddenItlwm)" = "$WANT" ] || { echo "staged kext is not $WANT - nothing done" >&2; exit 1; }
CMD=${1:-status}
if [[ $CMD == status ]]; then
  for P in $PROFILES; do echo "$P: kext $(sha $(bin $P) | cut -c1-8) (base $BASE, hybrid ${WANT:0:8}); $(bargs $P | grep -o 'itlaudit=[0-9a-fx]*') $(bargs $P | grep -o 'itlnekovar=[0-9]*')"; done; exit 0
fi
[[ $CMD == (kext|enable|disable) ]] || { echo "usage: zsh install.sh status|kext|enable|disable" >&2; exit 2; }
if [[ $CMD == disable ]]; then
  mkdir -p $BK; for P in $PROFILES; do cp $EFI/$P/config.plist $BK/config-$P.plist; setaudit $P 0x1ea87 0xea87; done; echo "Reboot to apply."; exit 0
fi
for P in $PROFILES; do
  g=$(sha $(bin $P) | cut -c1-8)
  [[ $g == $BASE || $g == ${WANT:0:8} ]] || { echo "$P holds $g, not $BASE: refusing" >&2; exit 1; }
done
mkdir -p $BK
for P in $PROFILES; do
  ditto $EFI/$P/Kexts/ForbiddenItlwm.kext $BK/$P/ForbiddenItlwm.kext; cp $EFI/$P/config.plist $BK/config-$P.plist
  E=$EFI/$P; rm -rf $E/Kexts/ForbiddenItlwm.kext.new; ditto $K $E/Kexts/ForbiddenItlwm.kext.new
  rm -rf $E/Kexts/ForbiddenItlwm.kext; mv $E/Kexts/ForbiddenItlwm.kext.new $E/Kexts/ForbiddenItlwm.kext
  [ "$(sha $(bin $P))" = "$WANT" ] || { echo "$P: copy verify FAILED - run: zsh $D/rollback.sh $BK" >&2; exit 1; }
  echo "$P: hybrid kext ${WANT:0:8} installed (old kext + config in $BK)"
  [[ $CMD == enable ]] && setaudit $P 0xea87 0x1ea87
  "$V" $E/config.plist | tail -1
done
echo "Reboot to apply. Rollback: zsh $D/rollback.sh $BK"
