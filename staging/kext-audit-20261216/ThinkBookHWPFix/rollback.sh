#!/bin/zsh
# Restore the newest installed-backup-* (1.1.8 83e34069) into EFI/OCXE. Quick alternative: add boot-arg -hphwpnosleepq.
set -eu
HERE=${0:A:h}; K=ThinkBookHWPFix; P=/Volumes/OCBOOT/EFI/OCXE
B=$(ls -d $HERE/installed-backup-* 2>/dev/null | tail -1); [ -n "$B" ] || { echo "no backup"; exit 1; }
rm -rf $P/Kexts/$K.kext; cp -R $B/$K.kext $P/Kexts/
echo "restored: $(shasum -a 256 $P/Kexts/$K.kext/Contents/MacOS/$K | cut -c1-8)"
~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate $P/config.plist | tail -1
