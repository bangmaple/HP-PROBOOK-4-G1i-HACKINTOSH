#!/bin/zsh
# Puts the previously installed HPECWake.kext (b2267f41, copy in rollback/) back into EFI/OCXE. No sudo.
set -eu
HERE=${0:A:h}; P=/Volumes/OCBOOT/EFI/OCXE; K=$P/Kexts/HPECWake.kext
rm -rf $K; ditto $HERE/rollback/HPECWake.kext $K
echo "restored: $(shasum -a 256 $K/Contents/MacOS/HPECWake | cut -c1-8) (expect b2267f41)"
$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate $P/config.plist | tail -1
