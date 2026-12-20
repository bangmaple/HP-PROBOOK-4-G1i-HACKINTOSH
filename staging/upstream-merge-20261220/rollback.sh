#!/bin/bash
# upstream-merge-20261220 rollback: put back the kext that install.sh backed up last. The user runs it (no sudo).
#   bash rollback.sh s0ix [ocxe|oc|both]
# Falls back to the known-good copies if no backup record exists:
#   OCXE -> HP 10d 68b47f9b (~/hackintosh/src/sleep-deep-review/s0ix-p10d/build/Release/S0ixStandby.kext)
#   OC   -> none: restore stock 0.10.5 a882c650 by hand (README, Rollback)
set -euo pipefail
EFI=${UM_EFI:-/Volumes/OCBOOT/EFI}
BK=${UM_BK:-$HOME/hackintosh/backups/upstream-merge-20261220}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
OCXE_FALLBACK=$HOME/hackintosh/src/sleep-deep-review/s0ix-p10d/build/Release/S0ixStandby.kext
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }

restore() {  # restore <profile> <kext> <binary>
  local P=$1 K=$2 B=$3; local SRC="" DST="$EFI/$1/Kexts/$2.kext"
  [ -f "$BK/$P-$K.last" ] && SRC=$(cat "$BK/$P-$K.last")
  if [ -z "$SRC" ] || [ ! -d "$SRC" ]; then
    [ "$P" = OCXE ] && [ "$K" = S0ixStandby ] && SRC=$OCXE_FALLBACK
  fi
  [ -n "$SRC" ] && [ -d "$SRC" ] || { echo "$P: no backup of $K found under $BK; restore by hand (README)"; exit 1; }
  cp -R "$SRC" "$DST.new"
  mv "$DST" "$DST.old" && mv "$DST.new" "$DST" && rm -rf "$DST.old"
  echo "$P: $K restored from $SRC -> $(sha "$DST/Contents/MacOS/$B" | cut -c1-8)"
  if [ -x "$OCV" ]; then "$OCV" "$EFI/$P/config.plist" | tail -1; fi
}

case "${1:-}" in
  s0ix)
    case "${2:-ocxe}" in
      ocxe) restore OCXE S0ixStandby S0ixStandby ;;
      oc)   restore OC S0ixStandby S0ixStandby ;;
      both) restore OCXE S0ixStandby S0ixStandby; restore OC S0ixStandby S0ixStandby ;;
      *) echo "profile: ocxe|oc|both"; exit 1 ;;
    esac ;;
  *) sed -n 2,6p "$0"; exit 1 ;;
esac
