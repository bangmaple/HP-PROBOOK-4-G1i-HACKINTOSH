#!/bin/zsh
# coreaudiod idle-CPU fix: VoodooHDA_BL AllowMSI=false (legacy INTx instead of MSI).
# Run by the USER (OCBOOT is user-writable, no sudo). One change per boot.
#   zsh install.sh status
#   zsh install.sh install      # swap ONLY Contents/Info.plist of VoodooHDA_BL.kext in EFI/OC and EFI/OCXE
#   zsh install.sh rollback     # put the original Info.plist (AllowMSI=true, 8e75f454) back
# OCSAFE / OCGOP are never touched (they keep the stock MSI plist as a fallback boot entry).
set -euo pipefail
HERE="${0:A:h}"
EFI=/Volumes/OCBOOT/EFI
PROFILES=(OC OCXE)
BIN_SHA=fa9cb9cc09fc3a587e274982fd05fd47dc450550fae72a4304c363d03b9ef952   # installed VoodooHDA_BL binary (unchanged)
OLD_PLIST="$HERE/Info.plist.installed"
OLD_SHA=8e75f454483456dc75daf1e73b68f843a2637951424f98955dd43365f86fb37f
NEW_PLIST="$HERE/kext/VoodooHDA_BL.kext/Contents/Info.plist"
NEW_SHA=$(grep ' kext/VoodooHDA_BL.kext/Contents/Info.plist$' "$HERE/SHA256SUMS" | awk '{print $1}')
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
sha() { shasum -a 256 "$1" | awk '{print $1}'; }
die() { echo "ERROR: $*" >&2; exit 1; }
[ -d "$EFI" ] || die "OCBOOT not mounted"
[ "$(sha "$OLD_PLIST")" = "$OLD_SHA" ] || die "staged original plist corrupted"
[ -n "$NEW_SHA" ] && [ "$(sha "$NEW_PLIST")" = "$NEW_SHA" ] || die "staged new plist sha mismatch"

status() {
  for P in OC OCXE OCSAFE OCGOP; do
    k="$EFI/$P/Kexts/VoodooHDA_BL.kext"; [ -d "$k" ] || continue
    s=$(sha "$k/Contents/Info.plist"); case $s in $OLD_SHA) n="MSI (original)";; $NEW_SHA) n="INTx (AllowMSI=false)";; *) n=UNKNOWN;; esac
    echo "$P: binary $(sha "$k/Contents/MacOS/VoodooHDA_BL" | cut -c1-8), Info.plist ${s:0:8} = $n"
  done
}
put() {  # $1 src plist, $2 expected-current sha (or "any"), $3 want sha
  local src=$1 cur=$2 want=$3 k
  mkdir -p "$HOME/hackintosh/backups"
  for P in $PROFILES; do
    k="$EFI/$P/Kexts/VoodooHDA_BL.kext"
    [ -d "$k" ] || die "$k missing"
    [ "$(sha "$k/Contents/MacOS/VoodooHDA_BL")" = "$BIN_SHA" ] || die "$P: VoodooHDA_BL binary is not fa9cb9cc (another kext build installed?) - not touching it"
    if [ "$cur" != any ] && [ "$(sha "$k/Contents/Info.plist")" != "$cur" ] && [ "$(sha "$k/Contents/Info.plist")" != "$want" ]; then
      die "$P: Info.plist is neither original nor staged ($(sha "$k/Contents/Info.plist" | cut -c1-8)) - not touching it"
    fi
    cp "$k/Contents/Info.plist" "$HOME/hackintosh/backups/VoodooHDA_BL-Info-$P-$(date +%Y%m%d-%H%M%S).plist"
    cp "$src" "$k/Contents/Info.plist"
    [ "$(sha "$k/Contents/Info.plist")" = "$want" ] || die "$P copy mismatch"
    echo "$P: Info.plist -> ${want:0:8}; ocvalidate: $([ -x "$OCV" ] && "$OCV" "$EFI/$P/config.plist" | tail -1 || echo 'n/a')"
  done
}
case "${1:-status}" in
  status) status ;;
  install) put "$NEW_PLIST" "$OLD_SHA" "$NEW_SHA"; status; echo "Reboot, then run: zsh $HERE/verify.sh" ;;
  rollback) put "$OLD_PLIST" any "$OLD_SHA"; status ;;
  *) die "usage: $0 status|install|rollback" ;;
esac
