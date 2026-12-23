#!/bin/bash
# eth-wake-20261223: S0ixStandby 0.10.62 -> 0.10.63 in EFI/OCXE. config.plist is not edited.
#   bash install.sh status | install | rollback
# EW_EFI / EW_BK point at a scratch copy for offline tests.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PART=XXXXXXXX-XXXX-XXXX-XXXX-XXXXXXXXXXXX      # OCBOOT, GPT partition UUID
NEW=3eee794ad13e7390047e0608016426043d0a6722c223e9731a375d7ae99c0174
OLD=d762e56a0a899b78b9dbd8954c31ed29b797006968c27c22e5daff55c0f59b4f
BK=${EW_BK:-$HOME/hackintosh/backups/eth-wake-20261223}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
if [ -n "${EW_EFI:-}" ]; then EFI=$EW_EFI; else
  MP=$(diskutil info -plist "$PART" | plutil -extract MountPoint raw -o - - 2>/dev/null || true)
  [ -n "$MP" ] || { echo "OCBOOT is not mounted. Run: sudo diskutil mount $PART"; exit 1; }
  EFI=$MP/EFI
fi
P=$EFI/OCXE; DST=$P/Kexts/S0ixStandby.kext; SRC=$HERE/kexts/S0ixStandby.kext
[ -f "$P/config.plist" ] || { echo "no $P/config.plist"; exit 1; }
sha() { if [ -f "$1/Contents/MacOS/S0ixStandby" ]; then shasum -a 256 "$1/Contents/MacOS/S0ixStandby" | cut -c1-64; else echo absent; fi; }
validate() { "$OCV" "$P/config.plist" | tail -1; [ "${PIPESTATUS[0]}" = 0 ] || { echo "ocvalidate reports a problem in $P/config.plist"; return 1; }; }
put() { # copy next to Kexts, check it, then swap; a failed copy leaves the old kext in place
  local T="$P/.ew-new" O="$P/.ew-old"
  rm -rf "$T" "$O"; cp -RX "$1" "$T"
  diff -r "$1" "$T" >/dev/null || { rm -rf "$T"; echo "copy does not match, nothing changed"; exit 1; }
  mv "$DST" "$O"
  mv "$T" "$DST" || { mv "$O" "$DST"; echo "swap failed, old kext restored"; exit 1; }
  rm -rf "$O"; sync
}
CUR=$(sha "$DST")
case "${1:-status}" in
  status)
    case "$CUR" in "$NEW") s="0.10.63 (this kit)";; "$OLD") s="0.10.62 (previous)";; *) s="other build";; esac
    echo "$DST: ${CUR:0:12} $s"; echo "backup: $(sha "$BK/S0ixStandby.kext" | cut -c1-12)"; validate ;;
  install)
    (cd "$HERE" && shasum -a 256 -c SHA256SUMS >/dev/null) || { echo "SHA256SUMS mismatch, refusing"; exit 1; }
    [ "$(sha "$SRC")" = "$NEW" ] || { echo "staged kext mismatch, refusing"; exit 1; }
    [ "$CUR" = "$NEW" ] && { echo "already installed"; exit 0; }
    [ "$CUR" = "$OLD" ] || { echo "installed is ${CUR:0:12}, expected ${OLD:0:12}: refusing"; exit 1; }
    validate
    mkdir -p "$BK"; [ -d "$BK/S0ixStandby.kext" ] || cp -RX "$DST" "$BK/S0ixStandby.kext"
    [ "$(sha "$BK/S0ixStandby.kext")" = "$OLD" ] || { echo "backup does not match, refusing"; exit 1; }
    put "$SRC"; validate; echo "installed $(sha "$DST" | cut -c1-12). Reboot to use it." ;;
  rollback)
    [ "$CUR" = "$NEW" ] || { echo "installed is ${CUR:0:12}, not this kit: nothing to roll back"; exit 1; }
    [ "$(sha "$BK/S0ixStandby.kext")" = "$OLD" ] || { echo "no valid backup in $BK"; exit 1; }
    put "$BK/S0ixStandby.kext"; validate; echo "rolled back to $(sha "$DST" | cut -c1-12). Reboot to use it." ;;
  *) echo "usage: bash install.sh status|install|rollback"; exit 1 ;;
esac
