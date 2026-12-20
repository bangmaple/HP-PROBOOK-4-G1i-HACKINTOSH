#!/bin/bash
# rtl-link-20261220: swap RealtekRTL8111 hp3 -> hp4 (link-poll watchdog) in OCXE. User runs it, no sudo.
#   bash install.sh [status]   show installed sha
#   bash install.sh ocxe       install into OCXE (backup first, ocvalidate after)
# RL_EFI / RL_BK only for offline tests on a scratch EFI copy.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${RL_EFI:-/Volumes/OCBOOT/EFI}
BK=${RL_BK:-$HOME/hackintosh/backups/rtl-link-20261220}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
NEW=e23d7ccb93c07e599e1dc9a690f3e15fee78fc8f215cd74f9ed53443d256a53a
OLD=a4188850bc89b98f885366c23035d30b62df6e1ae2bfa77404eae0a2afd8f953   # hp3 a4188850
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
B=Contents/MacOS/RealtekRTL8111
DST="$EFI/OCXE/Kexts/RealtekRTL8111.kext"
case "${1:-status}" in
  status) echo "OCXE: $(sha "$DST/$B" | cut -c1-8) (hp4 = ${NEW:0:8}, hp3 = ${OLD:0:8})" ;;
  ocxe)
    [ "$(sha "$HERE/RealtekRTL8111.kext/$B")" = "$NEW" ] || { echo "staged kext sha mismatch, refusing"; exit 1; }
    cur=$(sha "$DST/$B")
    [ "$cur" = "$NEW" ] && { echo "already hp4"; exit 0; }
    [ "$cur" = "$OLD" ] || { echo "installed is ${cur:0:8}, not hp3; refusing"; exit 1; }
    mkdir -p "$BK"; ts=$(date +%Y%m%d-%H%M%S)
    cp -R "$DST" "$BK/OCXE-RealtekRTL8111.kext-$ts"; echo "$BK/OCXE-RealtekRTL8111.kext-$ts" > "$BK/OCXE.last"
    cp -R "$HERE/RealtekRTL8111.kext" "$DST.new"; mv "$DST" "$DST.old" && mv "$DST.new" "$DST" && rm -rf "$DST.old"
    echo "OCXE: ${cur:0:8} -> $(sha "$DST/$B" | cut -c1-8) (backup $BK/OCXE-RealtekRTL8111.kext-$ts)"
    if [ -x "$OCV" ]; then "$OCV" "$EFI/OCXE/config.plist" | tail -1; else echo "ocvalidate not found: $OCV"; fi
    echo "Reboot into OCXE with the cable plugged, then: ioreg -rn RTL8111 | grep -E 'HP link poll|IOLinkStatus'" ;;
  *) sed -n 2,5p "$0"; exit 1 ;;
esac
