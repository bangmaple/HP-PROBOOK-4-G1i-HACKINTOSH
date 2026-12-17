#!/bin/zsh
# Installs the staged SMCHPSensors.kext into EFI/OCXE only (OC stays the fallback). No sudo, no config.plist change
# (the kext is already in OCXE Kernel > Add). Backs up the installed kext first. Run by the user, then reboot OCXE.
set -eu
HERE=${0:A:h}; P=/Volumes/OCBOOT/EFI/OCXE; K=$P/Kexts/SMCHPSensors.kext
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
[ -d $P ] || { echo "OCBOOT not mounted"; exit 1; }
want=7a8dd1708935fb92314a60a4bb234c0ae6cf20a7415e452622f96a9b020e9529
got=$(shasum -a 256 $HERE/SMCHPSensors.kext/Contents/MacOS/SMCHPSensors | cut -c1-64)
[ "$got" = "$want" ] || { echo "staged binary sha mismatch: $got"; exit 1; }
B=$HOME/hackintosh/backups/kext-audit-SMCHPSensors-OCXE-$(date +%Y%m%d-%H%M%S); mkdir -p $B
ditto $K $B/SMCHPSensors.kext; cp $P/config.plist $B/config.plist
echo "backup: $B (installed sha $(shasum -a 256 $K/Contents/MacOS/SMCHPSensors | cut -c1-8))"
rm -rf $K; ditto $HERE/SMCHPSensors.kext $K
echo "installed: $(shasum -a 256 $K/Contents/MacOS/SMCHPSensors | cut -c1-8) (expect 7a8dd170)"
$OCV $P/config.plist | tail -1
