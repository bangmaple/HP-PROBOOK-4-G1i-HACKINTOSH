#!/bin/bash
# upstream-merge-20261220: install the merged kexts. The user runs it (no sudo). One change per boot.
#   bash install.sh status
#   bash install.sh s0ix [ocxe|oc|both]   S0ixStandby 0.10.61 (default: ocxe, where HP 10d 68b47f9b is now)
# Only the kext bundle is swapped (same name/path, already enabled), so config.plist is not edited.
# Each swapped kext is backed up to ~/hackintosh/backups/upstream-merge-20261220/ first; ocvalidate runs after.
# UM_EFI / UM_BK are only for offline tests on a scratch EFI copy.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=${UM_EFI:-/Volumes/OCBOOT/EFI}
BK=${UM_BK:-$HOME/hackintosh/backups/upstream-merge-20261220}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate

S0IX_NEW=290282517618acccc35b4345b6e748ae9035589124d58d4d1d276613a68563c8
S0IX_OCXE_OLD=68b47f9b9b9014558b5b57bf4ea5b38be31d3de77d01e0793622b182f1dbe0a6   # HP 10d 0.10.51
S0IX_OC_OLD=a882c650fa5acb2cefeeb9b32c783bd9847fcfd0cab949fc7d1501dc4f8075f5     # stock 0.10.5 release

sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
validate() { if [ -x "$OCV" ]; then "$OCV" "$EFI/$1/config.plist" | tail -1; else echo "ocvalidate not found: $OCV"; fi; }

# swap <profile> <kext> <binary> <new-sha> <expected-old-sha...>
swap() {
  local P=$1 K=$2 B=$3 want=$4; shift 4
  local NEW="$HERE/$K/$K.kext" DST="$EFI/$P/Kexts/$K.kext"
  [ -d "$EFI/$P/Kexts" ] || { echo "$P: no Kexts dir under $EFI"; exit 1; }
  local got; got=$(sha "$NEW/Contents/MacOS/$B")
  [ "$got" = "$want" ] || { echo "staged $K sha mismatch ($got), refusing"; exit 1; }
  local cur; cur=$(sha "$DST/Contents/MacOS/$B")
  if [ "$cur" = "$want" ]; then echo "$P: $K already the merged build"; return; fi
  local ok=0; for o in "$@"; do [ "$cur" = "$o" ] && ok=1; done
  [ $ok = 1 ] || { echo "$P: installed $K is ${cur:0:8}, not the expected base; refusing (merge was done on that base)"; exit 1; }
  mkdir -p "$BK"
  local ts; ts=$(date +%Y%m%d-%H%M%S)
  cp -R "$DST" "$BK/$P-$K.kext-$ts"
  echo "$BK/$P-$K.kext-$ts" > "$BK/$P-$K.last"
  cp -R "$NEW" "$DST.new"
  mv "$DST" "$DST.old" && mv "$DST.new" "$DST" && rm -rf "$DST.old"
  echo "$P: $K ${cur:0:8} -> $(sha "$DST/Contents/MacOS/$B" | cut -c1-8) (backup $BK/$P-$K.kext-$ts)"
  validate "$P"
}

case "${1:-status}" in
  status)
    for P in OC OCXE; do echo "$P: S0ixStandby $(sha "$EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby" | cut -c1-8) (merged = ${S0IX_NEW:0:8})"; done ;;
  s0ix)
    case "${2:-ocxe}" in
      ocxe) swap OCXE S0ixStandby S0ixStandby "$S0IX_NEW" "$S0IX_OCXE_OLD" ;;
      oc)   swap OC   S0ixStandby S0ixStandby "$S0IX_NEW" "$S0IX_OC_OLD" "$S0IX_OCXE_OLD" ;;
      both) swap OCXE S0ixStandby S0ixStandby "$S0IX_NEW" "$S0IX_OCXE_OLD"; swap OC S0ixStandby S0ixStandby "$S0IX_NEW" "$S0IX_OC_OLD" "$S0IX_OCXE_OLD" ;;
      *) echo "profile: ocxe|oc|both"; exit 1 ;;
    esac
    echo "Reboot into the profile, then: ioreg -r -c S0ixStandby -d1 | grep -E '\"Version\"|EC replay|hibernation'" ;;
  *) sed -n 2,7p "$0"; exit 1 ;;
esac
