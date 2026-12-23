#!/bin/bash
# upstream-merge-20261223: swap merged kexts in EFI/OCXE. No sudo. config.plist is not edited.
#   bash install.sh status
#   bash install.sh s0ix|wifi|gpio|all
#   bash install.sh rollback s0ix|wifi|gpio|all
# UM_EFI / UM_BK point at a scratch copy for offline tests.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
P=${UM_EFI:-/Volumes/OCBOOT/EFI}/OCXE
BK=${UM_BK:-$HOME/hackintosh/backups/upstream-merge-20261223}
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate

sel() { # name, path under Kexts, new sha256, expected installed sha256 (prefix)
  case "$1" in
    s0ix) N=S0ixStandby;    D=S0ixStandby.kext;    NEW=d762e56a0a899b78b9dbd8954c31ed29b797006968c27c22e5daff55c0f59b4f; OLD=290282517618 ;;
    wifi) N=ForbiddenItlwm; D=ForbiddenItlwm.kext; NEW=8f6465984b111045efe72f76abf1675cbc13276be6f2c3e05afbc9d48447a342; OLD=cdfb468ee123 ;;
    gpio) N=VoodooGPIO;     D=VoodooI2C.kext/Contents/PlugIns/VoodooGPIO.kext; NEW=4b7bdcc676fa3f6bc49c8d41fa23a9adaf1e3d3441f4fc0392803ef6db457cab; OLD=4adf87a39771 ;;
    *) echo "unknown: $1 (s0ix|wifi|gpio|all)"; exit 1 ;;
  esac
  DST="$P/Kexts/$D"
}
sha() { if [ -f "$1/Contents/MacOS/$N" ]; then shasum -a 256 "$1/Contents/MacOS/$N" | cut -c1-64; else echo absent; fi; }
put() { # source kext -> DST; stage outside Kexts first so a failed copy leaves the old kext in place
  local T="$P/.um-new" O="$P/.um-old"
  rm -rf "$T" "$O"; cp -RX "$1" "$T"
  [ "$(sha "$T")" = "$(sha "$1")" ] || { rm -rf "$T"; echo "$N: copy does not match, nothing changed"; exit 1; }
  mv "$DST" "$O"
  mv "$T" "$DST" || { mv "$O" "$DST"; echo "$N: swap failed, old kext restored"; exit 1; }
  rm -rf "$O"; sync
}
one() {
  sel "$1"; local cur; cur=$(sha "$DST")
  [ "$(sha "$HERE/kexts/$N.kext")" = "$NEW" ] || { echo "$N: staged file sha mismatch, refusing"; exit 1; }
  [ "$cur" = "$NEW" ] && { echo "$N: already the merged build"; return; }
  case "$cur" in "$OLD"*) ;; *) echo "$N: installed is ${cur:0:12}, expected $OLD; refusing"; exit 1 ;; esac
  mkdir -p "$BK"
  if [ ! -d "$BK/$N.kext" ]; then cp -RX "$DST" "$BK/$N.kext"; fi
  [ "$(sha "$BK/$N.kext")" = "$cur" ] || { echo "$N: backup does not match the installed kext, refusing"; exit 1; }
  put "$HERE/kexts/$N.kext"; echo "$N: ${cur:0:12} -> $(sha "$DST" | cut -c1-12)"
}
back() {
  sel "$1"
  [ "$(sha "$DST")" = "$NEW" ] || { echo "$N: merged build not installed, nothing to roll back"; return; }
  case "$(sha "$BK/$N.kext")" in "$OLD"*) ;; *) echo "$N: no valid backup in $BK"; exit 1 ;; esac
  put "$BK/$N.kext"; echo "$N: rolled back to $(sha "$DST" | cut -c1-12)"
}
each() { local f=$1 a=${2:?s0ix|wifi|gpio|all}; if [ "$a" = all ]; then for x in s0ix wifi gpio; do $f $x; done; else $f "$a"; fi; "$OCV" "$P/config.plist" | tail -1; }
case "${1:-status}" in
  status) for x in s0ix wifi gpio; do sel $x; c=$(sha "$DST"); s=other; [ "$c" = "$NEW" ] && s=merged; case "$c" in "$OLD"*) s=previous ;; esac; echo "$N ${c:0:12} $s"; done ;;
  rollback) each back "${2:-}" ;;
  *) each one "$1" ;;
esac
