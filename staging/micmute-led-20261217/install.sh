#!/bin/zsh
# HP mic-mute key LED: VoodooHDA_BL x3m (51560e47) into EFI/OC + EFI/OCXE Kexts, and the micledd LaunchAgent.
# No sudo needed (OCBOOT is writable by the user, like install-x3l.sh). One change per boot:
#   zsh install.sh status
#   zsh install.sh kext            # backup kext + configs, copy x3m into OC and OCXE, sha check, ocvalidate -> reboot
#   (after the reboot) ./bin/micledd --test   # find which LED wiring this board uses (answers y/N)
#   zsh install.sh agent [MODE]    # LaunchAgent org.hp.micledd, MODE from --test (default 1); no reboot
#   zsh install.sh agent-remove    # stop + remove the agent and put the codec registers back (micledd --off)
#   zsh install.sh rollback        # agent-remove + VoodooHDA x3l 1be16e71 back into OC + OCXE -> reboot
# Kill switch without reinstalling: boot-arg vhda-micled=0 (kext refuses every LED call; x3m == x3l otherwise).
set -euo pipefail
HERE="${0:A:h}"
EFI=/Volumes/OCBOOT/EFI; PROFILES=(OC OCXE)
VBIN=Contents/MacOS/VoodooHDA_BL
NEW="$HERE/kext/VoodooHDA_BL.kext"; NEW_SHA=51560e4744d955d59ed89d144be312b1cce458fd53e273172fed1d3588fc914a
X3L="$HOME/hackintosh/usb/hdmi-audio-x3l-20261216/kext/VoodooHDA_BL.kext"; X3L_SHA=1be16e7171c9824bd4306cba2cb19b8b59a705a451b3fdaef467310b44d2f0e0
OCV="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
DIR="$HOME/Library/Application Support/micledd"; BIN="$DIR/micledd"
PL="$HOME/Library/LaunchAgents/org.hp.micledd.plist"; LOG="$HOME/Library/Logs/micledd.log"; DOM="gui/$(id -u)"
TS=$(date +%Y%m%d-%H%M%S)
sha() { [ -f "$1" ] && shasum -a 256 "$1" | awk '{print $1}' || echo absent; }
die() { echo "ERROR: $*" >&2; exit 1; }
[ "$(id -u)" -ne 0 ] || die "run as your normal user, not with sudo"
status() {
  for P in $PROFILES; do s=$(sha "$EFI/$P/Kexts/VoodooHDA_BL.kext/$VBIN"); case $s in $NEW_SHA) n=x3m;; $X3L_SHA) n=x3l;; *) n=other;; esac
    echo "  $P: VoodooHDA_BL ${s:0:8} ($n)"; done
  echo "  running: $(kextstat -l -b org.voodoo.driver.VoodooHDA | awk '{print $6,$7}'); boot-args: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^(vhda-|-vhda)' | tr '\n' ' ')"
  echo "  ioreg: $(ioreg -rc VoodooHDADevice -w0 | grep -o '"VoodooHDA-MicLED" = "[^"]*"' || echo 'no VoodooHDA-MicLED yet')"
  echo "  agent: $(launchctl print "$DOM/org.hp.micledd" 2>/dev/null | awk '/state =/{print $3; exit}' || true) ${PL:t} $([ -f "$PL" ] && echo present || echo absent)"
  [ -f "$LOG" ] && tail -3 "$LOG" | sed 's/^/  log: /' || true
}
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
agent_remove() {
  launchctl bootout "$DOM/org.hp.micledd" 2>/dev/null || true
  [ -x "$BIN" ] && "$BIN" --off >/dev/null 2>&1 || true
  rm -f "$PL" "$BIN"; echo "agent removed"
}
case "${1:-status}" in
status) status ;;
kext)
  [ -d "$EFI" ] || die "OCBOOT not mounted"
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || die "SHA256SUMS mismatch"
  B="$HOME/hackintosh/backups/micmute-led-$TS"; mkdir -p "$B"
  for P in $PROFILES; do mkdir -p "$B/$P"; cp -R "$EFI/$P/Kexts/VoodooHDA_BL.kext" "$B/$P/"; cp -p "$EFI/$P/config.plist" "$B/$P/"; done
  echo "$B" > "$HERE/.last-backup"; echo "backup: $B"
  swap "$NEW" "$NEW_SHA"; status; echo "Reboot (OC or OCXE). Then: $HERE/bin/micledd --test" ;;
agent)
  MODE=${2:-1}; [[ "$MODE" == [1-5] ]] || die "MODE must be 1..5 (from micledd --test)"
  [ "$(sha "$HERE/bin/micledd")" = "$(awk '$2=="bin/micledd"{print $1}' "$HERE/SHA256SUMS")" ] || die "bin/micledd sha mismatch"
  "$HERE/bin/micledd" --status >/dev/null || die "VoodooHDA x3m not running (install.sh kext + reboot first), or vhda-micled=0"
  launchctl bootout "$DOM/org.hp.micledd" 2>/dev/null || true
  mkdir -p "$DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
  install -m 755 "$HERE/bin/micledd" "$BIN"
  cat > "$PL" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.micledd</string>
  <key>ProgramArguments</key><array><string>$BIN</string><string>--mode</string><string>$MODE</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>ProcessType</key><string>Background</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
PL
  plutil -lint "$PL"
  launchctl bootstrap "$DOM" "$PL"
  sleep 2; tail -3 "$LOG" ;;
agent-remove) agent_remove ;;
rollback)
  agent_remove
  [ -d "$EFI" ] || die "OCBOOT not mounted"
  if [ -d "$X3L" ]; then swap "$X3L" "$X3L_SHA"
  else B=$(cat "$HERE/.last-backup"); for P in $PROFILES; do rm -rf "$EFI/$P/Kexts/VoodooHDA_BL.kext"; cp -R "$B/$P/VoodooHDA_BL.kext" "$EFI/$P/Kexts/"; done; fi
  status; echo "Reboot." ;;
*) die "status | kext | agent [MODE] | agent-remove | rollback" ;;
esac
