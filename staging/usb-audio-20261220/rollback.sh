#!/bin/zsh
# zsh rollback.sh oc        (no sudo)  re-enable VoodooHDA_BL in OC + OCXE. Do this first.
# sudo zsh rollback.sh aux            remove the LE kext and restore the Aux KC saved by install-aux.sh. Refuses
#                                     while OC/OCXE still have VoodooHDA_BL disabled (that would leave no audio).
set -eu
HERE="${0:A:h}"; EFI=/Volumes/OCBOOT/EFI; OCV=~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
case "${1:-}" in
oc)
  [ "$(id -u)" != 0 ] || { echo "do not run as root"; exit 1; }
  BK=$(cat ~/hackintosh/backups/usb-audio-LAST)
  for p in OC OCXE; do
    cur=$(shasum -a 256 $EFI/$p/config.plist | cut -d' ' -f1)
    if [ "$cur" = "$(cut -d' ' -f1 $BK/$p.config.plist.post.sha)" ]; then cp -p $BK/$p.config.plist.orig $EFI/$p/config.plist   # untouched since install: restore byte-exact
    else python3 -I "$HERE/oc-entry.py" $EFI/$p/config.plist enable >/dev/null; fi                                            # edited since: only flip the flag
    $OCV $EFI/$p/config.plist | tail -1
    [ "$(python3 -I "$HERE/oc-entry.py" $EFI/$p/config.plist status)" = true ] || { echo "$p still disabled"; exit 1; }
  done
  echo "OC/OCXE re-enabled. Reboot." ;;
aux)
  [ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
  for p in OC OCXE; do [ "$(python3 -I "$HERE/oc-entry.py" $EFI/$p/config.plist status)" = true ] || { echo "$p has VoodooHDA_BL disabled: run 'zsh rollback.sh oc' first"; exit 1; }; done
  BK=$(ls -d /var/db/vhda-le-backup-* | tail -1)
  rm -rf /Library/Extensions/VoodooHDA.kext
  ditto --noextattr "$BK/AuxiliaryKernelExtensions.kc" /Library/KernelCollections/AuxiliaryKernelExtensions.kc
  echo "restored Aux KC from $BK. Reboot." ;;
*) echo "usage: rollback.sh oc | sudo rollback.sh aux"; exit 1 ;;
esac
