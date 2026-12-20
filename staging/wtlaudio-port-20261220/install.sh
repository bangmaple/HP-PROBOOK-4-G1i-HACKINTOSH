#!/bin/zsh
# VoodooHDA_BL x3n (WTLAudio hardening port) over x3m 51560e47 in EFI/OC + EFI/OCXE. No sudo. Refuses unless BOTH profiles hold x3m.
#   zsh install.sh status | zsh install.sh kext   (then reboot; rollback: zsh rollback.sh)
set -euo pipefail
HERE="${0:A:h}"; EFI=/Volumes/OCBOOT/EFI; PROFILES=(OC OCXE); VBIN=Contents/MacOS/VoodooHDA_BL
NEW="$HERE/kext/VoodooHDA_BL.kext"; NEW_SHA=14f72edd5e8046c37cf233a4b2d1c15908ea0ca13e7f50f36b3bf307b14cac01
OLD_SHA=51560e4744d955d59ed89d144be312b1cce458fd53e273172fed1d3588fc914a
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"; TS=$(date +%Y%m%d-%H%M%S)
sha() { [ -f "$1" ] && shasum -a 256 "$1" | awk '{print $1}' || echo absent; }
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || die "run as your normal user, not sudo"
status() { for P in $PROFILES; do s=$(sha "$EFI/$P/Kexts/VoodooHDA_BL.kext/$VBIN"); case $s in $NEW_SHA) n=x3n;; $OLD_SHA) n=x3m;; *) n=other;; esac; echo "  $P: ${s:0:8} ($n)"; done; }
case "${1:-status}" in
status) status ;;
kext)
  [ -d "$EFI" ] || die "OCBOOT not mounted"
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || die "SHA256SUMS mismatch"
  for P in $PROFILES; do [ "$(sha "$EFI/$P/Kexts/VoodooHDA_BL.kext/$VBIN")" = "$OLD_SHA" ] || die "$P does not hold x3m 51560e47; refusing"; done
  B="$HOME/hackintosh/backups/wtlaudio-port-$TS"; mkdir -p "$B"
  for P in $PROFILES; do mkdir -p "$B/$P"; cp -R "$EFI/$P/Kexts/VoodooHDA_BL.kext" "$B/$P/"; cp -p "$EFI/$P/config.plist" "$B/$P/"; done
  echo "backup: $B"
  for P in $PROFILES; do d="$EFI/$P/Kexts/VoodooHDA_BL.kext"; rm -rf "$d"; cp -R "$NEW" "$d"
    [ "$(sha "$d/$VBIN")" = "$NEW_SHA" ] || die "$P copy sha mismatch; run rollback.sh"
    echo "$P: x3n in place; ocvalidate: $("$OCV" "$EFI/$P/config.plist" | tail -1)"; done
  status; echo "Reboot." ;;
*) die "usage: install.sh status|kext" ;;
esac
