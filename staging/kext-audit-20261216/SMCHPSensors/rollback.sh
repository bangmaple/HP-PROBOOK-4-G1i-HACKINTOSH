#!/bin/zsh
# Puts the previously installed SMCHPSensors.kext (dfc0d401, copy in rollback/) back into EFI/OCXE. No sudo.
set -eu
HERE=${0:A:h}; P=/Volumes/OCBOOT/EFI/OCXE; K=$P/Kexts/SMCHPSensors.kext
rm -rf $K; ditto $HERE/rollback/SMCHPSensors.kext $K
echo "restored: $(shasum -a 256 $K/Contents/MacOS/SMCHPSensors | cut -c1-8) (expect dfc0d401)"
$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate $P/config.plist | tail -1
