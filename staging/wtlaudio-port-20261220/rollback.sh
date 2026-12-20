#!/bin/zsh
# Put VoodooHDA_BL x3m 51560e47 back into EFI/OC + EFI/OCXE. Refuses unless both profiles hold x3n.
set -euo pipefail
HERE="${0:A:h}"; EFI=/Volumes/OCBOOT/EFI; VBIN=Contents/MacOS/VoodooHDA_BL
OLD="$HOME/hackintosh/usb/micmute-led-20261217/kext/VoodooHDA_BL.kext"; OLD_SHA=51560e4744d955d59ed89d144be312b1cce458fd53e273172fed1d3588fc914a
NEW_SHA=14f72edd5e8046c37cf233a4b2d1c15908ea0ca13e7f50f36b3bf307b14cac01; OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
sha() { [ -f "$1" ] && shasum -a 256 "$1" | awk '{print $1}' || echo absent; }
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || die "run as your normal user, not sudo"
[ "$(sha "$OLD/$VBIN")" = "$OLD_SHA" ] || die "x3m source kext sha mismatch"
for P in OC OCXE; do [ "$(sha "$EFI/$P/Kexts/VoodooHDA_BL.kext/$VBIN")" = "$NEW_SHA" ] || die "$P does not hold x3n; refusing"; done
for P in OC OCXE; do d="$EFI/$P/Kexts/VoodooHDA_BL.kext"; rm -rf "$d"; cp -R "$OLD" "$d"
  [ "$(sha "$d/$VBIN")" = "$OLD_SHA" ] || die "$P copy sha mismatch"; echo "$P: x3m restored; ocvalidate: $("$OCV" "$EFI/$P/config.plist" | tail -1)"; done
echo "Reboot."
