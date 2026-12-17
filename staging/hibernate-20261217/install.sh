#!/bin/zsh
# Hibernation EFI change, one profile per boot (OCXE first, OC after OCXE passed). No sudo (OCBOOT is user-writable).
#   zsh install.sh                 OCXE only: HibernationFixup 1.5.4 + Misc>Boot>HibernateMode NVRAM + boot-arg hbfx-ahbm=65
#   zsh install.sh OC              the same for EFI/OC (only after the OCXE boot + test passed)
#   zsh install.sh OCXE --off      roll back one profile (kext removed, HibernateMode None, hbfx-* boot-args removed)
#   zsh install.sh OCXE --dry-run  build + ocvalidate in a temp file, write nothing to OCBOOT
# Fallback switches (one per boot, only when the README says so): --discard-map --no-pci-patch --reset-hwsig --debug-log
# The edit is built from the LIVE config (make-config.py), so later EFI changes are kept. config/*.config.plist are
# reference copies with PlatformInfo blanked: never copy them to OCBOOT.
# OCSAFE / OCGOP are never touched: they stay HibernateMode None = guaranteed cold boot (F9 fallback).
set -eu
HERE=${0:A:h}
EFI=/Volumes/OCBOOT/EFI
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
TS=$(date +%Y%m%d-%H%M%S)
P=OCXE; DRY=0; OFF=0; PASS=()
for a in "$@"; do
  case $a in OC|OCXE) P=$a;; --dry-run) DRY=1;; --off) OFF=1; PASS+=(--off);; --*) PASS+=("$a");; *) echo "unknown arg $a"; exit 1;; esac
done
KEXT_SHA=b188829df4a24da1122e843bc1c7442681742bb42a34120226d692dbd4294630   # acidanthera RELEASE 1.5.4 (zip 89f50c51…)
KSRC=$HERE/kexts/HibernationFixup.kext
if [[ " ${PASS[*]} " == *" --debug-log "* ]]; then
  KSRC=$HERE/kexts-debug/HibernationFixup.kext; KEXT_SHA=e89b16e2337db1a9c8b62eb390956f9b13b677bc498930db10b184676adc52a7
fi

[ -d $EFI/$P ] || { echo "OCBOOT not mounted or no EFI/$P"; exit 1; }
if [ $OFF -eq 0 ]; then
  got=$(shasum -a 256 $KSRC/Contents/MacOS/HibernationFixup | cut -d' ' -f1)
  [ "$got" = "$KEXT_SHA" ] || { echo "kext sha mismatch: $got"; exit 1; }
  if [ $P = OC ] && [ $DRY -eq 0 ] && ! [ -d $EFI/OCXE/Kexts/HibernationFixup.kext ]; then
    echo "OCXE does not have the change yet: install and test OCXE first (zsh install.sh)"; exit 1
  fi
fi

CFG=$EFI/$P/config.plist
TMP=$(mktemp -t hibcfg)
python3 -I $HERE/make-config.py $CFG $TMP "${PASS[@]}"
$OCV $TMP | tail -1 | grep -q "No issues found" || { echo "ocvalidate FAILED for $P"; $OCV $TMP; rm -f $TMP; exit 1; }
len=$(python3 -I -c "import plistlib,sys;print(len(plistlib.load(open(sys.argv[1],'rb'))['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args']))" $TMP)
[ $len -lt 1015 ] || { echo "boot-args would be $len bytes (kernel keeps 1023): refusing"; rm -f $TMP; exit 1; }
if [ $DRY -eq 1 ]; then rm -f $TMP; echo "[dry-run] $P ok, boot-args $len bytes"; exit 0; fi

mkdir -p $HOME/hackintosh/backups
cp -p $CFG $HOME/hackintosh/backups/config-$P-prehib-$TS.plist
rm -rf $EFI/$P/Kexts/HibernationFixup.kext
[ $OFF -eq 1 ] || cp -R $KSRC $EFI/$P/Kexts/
cp $TMP $CFG; rm -f $TMP
echo "$P: $($OCV $CFG | tail -1)  boot-args $len bytes"
[ $OFF -eq 1 ] || echo "$P: kext $(shasum -a 256 $EFI/$P/Kexts/HibernationFixup.kext/Contents/MacOS/HibernationFixup | cut -c1-8)"
echo "Backup: ~/hackintosh/backups/config-$P-prehib-$TS.plist"
echo "HP-NOTES line: $(date '+%m-%d %H:%M') hibernate $([ $OFF -eq 1 ] && echo REMOVED from || echo installed in) $P (HibernationFixup 1.5.4 b188829d, HibernateMode NVRAM, hbfx-ahbm=65); rollback: zsh usb/hibernate-20261217/install.sh $P --off"
[ $OFF -eq 1 ] || echo "Next: reboot into $P, then: zsh $HERE/check-hib.sh boot"
