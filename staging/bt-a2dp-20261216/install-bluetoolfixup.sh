#!/bin/zsh
# install-bluetoolfixup.sh install|rollback|status [OC|OCXE|both]   (default profile: OCXE = trial first)
# Replaces EFI/<P>/Kexts/BlueToolFixup.kext with the staged Dortania 2.7.3-eea2846 build
# (superset of the installed 2.7.3 REL-2026-03-20; the new patch is inert until -btlfxa2dpcheck is in boot-args).
# The kext's Kernel->Add entry already exists, so config.plist is NOT touched here. No sudo needed.
set -eu
HERE=${0:A:h}
NEW=$HERE/kext/BlueToolFixup.kext
NEWSHA=1f59a3888be04dd8d5a4cc6d3c1148c5c1ffc90f84205f702a3c8bbb53f5700e
OLDSHA=e11fc0299c230e716fbbb9d2eb6df54c1494338a9201f903bab22c410ff57f0b
OCV=~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
CMD=${1:-status}; WHICH=${2:-OCXE}
case $WHICH in both) PROFILES=(OC OCXE);; OC|OCXE) PROFILES=($WHICH);; *) echo "profile OC|OCXE|both"; exit 1;; esac
sha() { shasum -a 256 "$1/Contents/MacOS/BlueToolFixup" | cut -d' ' -f1; }
[[ $(sha $NEW) == $NEWSHA ]] || { echo "staged kext sha mismatch"; exit 1; }
for P in $PROFILES; do
  K=/Volumes/OCBOOT/EFI/$P/Kexts/BlueToolFixup.kext
  BK=$HERE/installed-backup/$P/BlueToolFixup.kext
  case $CMD in
    status) echo "$P: $(sha $K | cut -c1-12)  (new ${NEWSHA:0:12}, old ${OLDSHA:0:12})";;
    install)
      if [[ ! -d $BK ]]; then mkdir -p ${BK:h}; cp -R $K $BK; fi
      rm -rf $K; cp -R $NEW $K
      echo "$P: installed $(sha $K | cut -c1-12)"; $OCV /Volumes/OCBOOT/EFI/$P/config.plist | tail -1;;
    rollback)
      [[ -d $BK ]] || { echo "$P: no backup in $BK"; exit 1; }
      rm -rf $K; cp -R $BK $K
      echo "$P: restored $(sha $K | cut -c1-12)"; $OCV /Volumes/OCBOOT/EFI/$P/config.plist | tail -1;;
    *) echo "usage: $0 install|rollback|status [OC|OCXE|both]"; exit 1;;
  esac
done
