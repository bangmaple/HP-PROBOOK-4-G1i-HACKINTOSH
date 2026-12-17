#!/bin/zsh
# VoodooHDA_BL x3l (1be16e71) into EFI/OC + EFI/OCXE Kexts (same pattern as hdmi-audio-x3 'vhda-kext'). No sudo needed.
#   zsh install-x3l.sh status
#   zsh install-x3l.sh install     # backup current kext (both profiles) + configs, copy x3l, check sha, ocvalidate; reboot
#   zsh install-x3l.sh rollback    # restore x3k aaf007d6 from the hdmi-audio-x3 kit (or the backup made by install)
# No config.plist change: x3l needs no new boot-arg (vhda-lateprobe=2 stays). Opt-outs for A/B (boot-arg, not needed):
#   vhda-x3l=0 (x3k volume/mute behaviour), vhda-sleepfix=0 (x3k timer/suspend behaviour).
set -euo pipefail
HERE="${0:A:h}"
EFI=/Volumes/OCBOOT/EFI; PROFILES=(OC OCXE)
VBIN=Contents/MacOS/VoodooHDA_BL
NEW="$HERE/kext/VoodooHDA_BL.kext"; NEW_SHA=1be16e7171c9824bd4306cba2cb19b8b59a705a451b3fdaef467310b44d2f0e0
X3K="$HOME/hackintosh/usb/hdmi-audio-x3-20261215/voodoohda/kext/VoodooHDA_BL.kext"; X3K_SHA=aaf007d6bac4ba2adadeb46624426bee42576e52de491d7598ba81246cd0187c
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
TS=$(date +%Y%m%d-%H%M%S)
sha() { [ -f "$1" ] && shasum -a 256 "$1" | awk '{print $1}' || echo absent; }
die() { echo "ERROR: $*" >&2; exit 1; }
status() { for P in $PROFILES; do s=$(sha "$EFI/$P/Kexts/VoodooHDA_BL.kext/$VBIN"); case $s in $NEW_SHA) n=x3l;; $X3K_SHA) n=x3k;; *) n=other;; esac
  echo "  $P: VoodooHDA_BL ${s:0:8} ($n)"; done
  echo "  running: $(kextstat -l -b org.voodoo.driver.VoodooHDA | awk '{print $6,$7}'); boot-args: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(vhda-|-vhda)' | tr '\n' ' ')"; }
swap() {  # swap <src> <sha>
  local src=$1 want=$2 P dst
  [ "$(sha "$src/$VBIN")" = "$want" ] || die "source $src sha mismatch"
  for P in $PROFILES; do
    dst="$EFI/$P/Kexts/VoodooHDA_BL.kext"; [ -d "$dst" ] || die "$dst missing"
    rm -rf "$dst"; cp -R "$src" "$dst"
    [ "$(sha "$dst/$VBIN")" = "$want" ] || die "$P copy sha mismatch; run rollback"
    echo "$P: VoodooHDA_BL ${want:0:8} in place; ocvalidate: $("$OCV" "$EFI/$P/config.plist" | tail -1)"
  done
}
case "${1:-status}" in
status) status ;;
install)
  [ -d "$EFI" ] || die "OCBOOT not mounted"
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || die "SHA256SUMS mismatch"
  B="$HOME/hackintosh/backups/vhda-x3l-$TS"; mkdir -p "$B"
  for P in $PROFILES; do mkdir -p "$B/$P"; cp -R "$EFI/$P/Kexts/VoodooHDA_BL.kext" "$B/$P/"; cp -p "$EFI/$P/config.plist" "$B/$P/"; done
  echo "$B" > "$HERE/.last-backup"; echo "backup: $B"
  swap "$NEW" "$NEW_SHA"; status; echo "Reboot (OC or OCXE). Then: zsh capture-hp-switch.sh" ;;
rollback)
  [ -d "$EFI" ] || die "OCBOOT not mounted"
  if [ -d "$X3K" ]; then swap "$X3K" "$X3K_SHA"
  else B=$(cat "$HERE/.last-backup"); for P in $PROFILES; do rm -rf "$EFI/$P/Kexts/VoodooHDA_BL.kext"; cp -R "$B/$P/VoodooHDA_BL.kext" "$EFI/$P/Kexts/"; done; fi
  status; echo "Reboot." ;;
*) die "status | install | rollback" ;;
esac
