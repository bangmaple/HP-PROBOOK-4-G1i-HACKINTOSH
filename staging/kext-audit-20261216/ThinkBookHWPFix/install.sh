#!/bin/zsh
# Install ThinkBookHWPFix 1.1.9-hp into EFI/OCXE only (no sudo needed; OCBOOT must be mounted). Run by the user.
set -eu
HERE=${0:A:h}; K=ThinkBookHWPFix; P=/Volumes/OCBOOT/EFI/OCXE
WANT=$(awk '/MacOS\/ThinkBookHWPFix$/{print $1}' $HERE/SHA256SUMS)
[ -d $P/Kexts ] || { echo "OCBOOT/OCXE not mounted"; exit 1; }
GOT=$(shasum -a 256 $HERE/$K.kext/Contents/MacOS/$K | cut -d' ' -f1)
[ "$GOT" = "$WANT" ] || { echo "staged kext sha mismatch"; exit 1; }
TS=$(date +%Y%m%d-%H%M%S); B=$HERE/installed-backup-$TS; mkdir -p $B ~/hackintosh/backups
cp -R $P/Kexts/$K.kext $B/; cp $P/config.plist ~/hackintosh/backups/config-OCXE-hwpfix119-$TS.plist
echo "backup: $B ($(shasum -a 256 $B/$K.kext/Contents/MacOS/$K | cut -c1-8))"
rm -rf $P/Kexts/$K.kext; cp -R $HERE/$K.kext $P/Kexts/
echo "installed: $(shasum -a 256 $P/Kexts/$K.kext/Contents/MacOS/$K | cut -c1-8) (want ${WANT[1,8]})"
~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate $P/config.plist | tail -1
echo "Reboot into OCXE. Verify: sysctl -n debug.hphwp.version (119) ; sysctl -n debug.hphwp.status | grep -E '^v1|SLEEPQ|DC_PL4'"
