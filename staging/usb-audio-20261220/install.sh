#!/bin/zsh
# STEP 2 of 2 (no sudo): disable the embedded-family VoodooHDA_BL in OC + OCXE so the Aux-KC VoodooHDA
# (links Apple's IOAudioFamily) is the only VoodooHDA. Refuses unless step 1 is in place and the
# installed VoodooHDA_BL is the build this was analysed against.  OCGOP/OCSAFE are left untouched.
set -eu
HERE="${0:A:h}"; EFI=/Volumes/OCBOOT/EFI; OCV=~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BL_SHA=14f72edd5e8046c37cf233a4b2d1c15908ea0ca13e7f50f36b3bf307b14cac01
LE_SHA=$(awk '/MacOS\/VoodooHDA$/{print $1}' "$HERE/SHA256SUMS")
[ "$(id -u)" != 0 ] || { echo "do not run as root"; exit 1; }
[ -w "$EFI/OC/config.plist" ] || { echo "OCBOOT not mounted/writable"; exit 1; }
[ "$(shasum -a 256 /Library/Extensions/VoodooHDA.kext/Contents/MacOS/VoodooHDA 2>/dev/null | cut -d' ' -f1)" = "$LE_SHA" ] || { echo "step 1 missing: /Library/Extensions/VoodooHDA.kext is not the staged build (run: sudo zsh install-aux.sh)"; exit 1; }
kmutil inspect -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc --no-header 2>/dev/null | grep -q "org.voodoo.driver.VoodooHDA.*3.7.5d1" || { echo "Aux KC does not contain VoodooHDA 3.7.5d1 (step 1 not done or Aux KC stale)"; exit 1; }
for p in OC OCXE; do
  [ "$(shasum -a 256 $EFI/$p/Kexts/VoodooHDA_BL.kext/Contents/MacOS/VoodooHDA_BL | cut -d' ' -f1)" = "$BL_SHA" ] || { echo "$p: installed VoodooHDA_BL is not $BL_SHA:l[1,12], refuse"; exit 1; }
  [ "$(python3 -I "$HERE/oc-entry.py" $EFI/$p/config.plist status)" = true ] || { echo "$p: VoodooHDA_BL entry already disabled, refuse"; exit 1; }
done
BK=~/hackintosh/backups/usb-audio-$(date +%Y%m%d-%H%M%S); mkdir -p $BK
for p in OC OCXE; do cp -p $EFI/$p/config.plist $BK/$p.config.plist.orig; done
for p in OC OCXE; do
  python3 -I "$HERE/oc-entry.py" $EFI/$p/config.plist disable >/dev/null
  plutil -lint $EFI/$p/config.plist >/dev/null
  $OCV $EFI/$p/config.plist | tail -2
  shasum -a 256 $EFI/$p/config.plist > $BK/$p.config.plist.post.sha
done
echo $BK > ~/hackintosh/backups/usb-audio-LAST
echo "Done. Backup $BK. Reboot. Check: kextstat | grep -iE 'VoodooHDA|IOAudioFamily|USBAudio' (VoodooHDA 3.7.5d1, no duplicate-class error in 'log show --last 5m --predicate \"process==\\\"kernel\\\" AND eventMessage CONTAINS \\\"duplicate\\\"\"')."
echo "Rollback: zsh $HERE/rollback.sh oc   (then optionally sudo zsh $HERE/rollback.sh aux)"
