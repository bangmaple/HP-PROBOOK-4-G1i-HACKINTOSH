#!/bin/zsh
# Installs the staged HPECWake.kext into EFI/OCXE only (OC stays the fallback). No sudo, no config.plist change
# (the kext is already in OCXE Kernel > Add). Backs up the installed kext first. Run by the user, then reboot OCXE.
set -eu
HERE=${0:A:h}; P=/Volumes/OCBOOT/EFI/OCXE; K=$P/Kexts/HPECWake.kext
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
[ -d $P ] || { echo "OCBOOT not mounted"; exit 1; }
want=8724c44bb3801441971fb8ac8cb9a33dc76714c47fb1d3338c6687090af32941
got=$(shasum -a 256 $HERE/HPECWake.kext/Contents/MacOS/HPECWake | cut -c1-64)
[ "$got" = "$want" ] || { echo "staged binary sha mismatch: $got"; exit 1; }
B=$HOME/hackintosh/backups/kext-audit-HPECWake-OCXE-$(date +%Y%m%d-%H%M%S); mkdir -p $B
ditto $K $B/HPECWake.kext; cp $P/config.plist $B/config.plist
echo "backup: $B (installed sha $(shasum -a 256 $K/Contents/MacOS/HPECWake | cut -c1-8))"
rm -rf $K; ditto $HERE/HPECWake.kext $K
echo "installed: $(shasum -a 256 $K/Contents/MacOS/HPECWake | cut -c1-8) (expect 8724c44b)"
$OCV $P/config.plist | tail -1
