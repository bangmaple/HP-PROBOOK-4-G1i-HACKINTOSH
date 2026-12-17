#!/bin/zsh
# Hibernation enable/disable for EFI/OC + EFI/OCXE (kept identical). No sudo needed (OCBOOT is user-writable).
#   zsh install.sh            install HibernationFixup 1.5.4 + HibernateMode NVRAM + hbfx-ahbm=65 (one change, one boot)
#   zsh install.sh --off      roll back (kext removed, HibernateMode None, hbfx-* boot-args removed)
#   zsh install.sh --dry-run  show what would change, write nothing to OCBOOT
# Extra make-config.py switches (--discard-map, --no-pci-patch, --reset-hwsig, --debug-log) are passed through.
# OCSAFE / OCGOP are never touched: they stay HibernateMode None = guaranteed cold boot (F9 fallback).
set -eu
HERE=${0:A:h}
EFI=/Volumes/OCBOOT/EFI
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
TS=$(date +%Y%m%d-%H%M%S)
DRY=0; OFF=0; PASS=()
for a in "$@"; do
  case $a in --dry-run) DRY=1;; --off) OFF=1; PASS+=(--off);; *) PASS+=("$a");; esac
done
KEXT_SHA=b188829df4a24da1122e843bc1c7442681742bb42a34120226d692dbd4294630   # RELEASE 1.5.4 binary
KSRC=$HERE/kexts/HibernationFixup.kext
[[ " ${PASS[*]} " == *" --debug-log "* ]] && { KSRC=$HERE/kexts-debug/HibernationFixup.kext; KEXT_SHA=e89b16e2337db1a9c8b62eb390956f9b13b677bc498930db10b184676adc52a7; }

[ -d $EFI/OC ] || { echo "OCBOOT not mounted"; exit 1; }
cmp -s $EFI/OC/config.plist $EFI/OCXE/config.plist || echo "WARNING: OC and OCXE configs differ before the change (both get the same edit)"
if [ $OFF -eq 0 ]; then
  got=$(shasum -a 256 $KSRC/Contents/MacOS/HibernationFixup | cut -d' ' -f1)
  [ "$got" = "$KEXT_SHA" ] || { echo "kext sha mismatch: $got"; exit 1; }
fi

mkdir -p $HOME/hackintosh/backups
for P in OC OCXE; do
  CFG=$EFI/$P/config.plist
  TMP=$(mktemp -t hibcfg)
  python3 -I $HERE/make-config.py $CFG $TMP "${PASS[@]}"
  $OCV $TMP | tail -1 | grep -q "No issues found" || { echo "ocvalidate FAILED for $P"; $OCV $TMP; rm -f $TMP; exit 1; }
  if [ $DRY -eq 1 ]; then rm -f $TMP; echo "[dry-run] $P ok"; continue; fi
  cp -p $CFG $HOME/hackintosh/backups/config-$P-prehib-$TS.plist
  if [ $OFF -eq 1 ]; then
    rm -rf $EFI/$P/Kexts/HibernationFixup.kext
  else
    rm -rf $EFI/$P/Kexts/HibernationFixup.kext
    cp -R $KSRC $EFI/$P/Kexts/
  fi
  cp $TMP $CFG; rm -f $TMP
  echo "$P: $($OCV $CFG | tail -1)"
  [ $OFF -eq 1 ] || echo "$P: kext $(shasum -a 256 $EFI/$P/Kexts/HibernationFixup.kext/Contents/MacOS/HibernationFixup | cut -c1-8)"
done
[ $DRY -eq 1 ] && exit 0
echo "Backups: ~/hackintosh/backups/config-{OC,OCXE}-prehib-$TS.plist"
echo "HP-NOTES line: $(date '+%m-%d %H:%M') hibernation stage A $([ $OFF -eq 1 ] && echo REMOVED || echo installed) OC+OCXE (HibernationFixup 1.5.4 b188829d, HibernateMode NVRAM, hbfx-ahbm=65); rollback: zsh usb/hibernation-20261215/install.sh --off"
echo "Next: reboot, then: zsh $HERE/check-hib.sh boot"
