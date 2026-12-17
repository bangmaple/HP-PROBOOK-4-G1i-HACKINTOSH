#!/bin/bash
# Install / remove the hpfnkeysd LaunchAgent for the current user. No sudo, no reboot.
#   bash install-agent.sh              install: F20 (= HP mic-mute key via SSDT-HPFNKEYS) toggles the microphone
#   bash install-agent.sh --airplane   also handle an Intel-HID airplane key (not on the ProBook 4 G1i 14)
#   bash install-agent.sh --remove   stop and remove it
# Files: ~/Library/Application Support/hpfnkeys/hpfnkeysd, ~/Library/LaunchAgents/org.hp.hpfnkeys.plist,
#        log ~/Library/Logs/hpfnkeysd.log, state ~/Library/Application Support/hpfnkeys/*.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
WANT=095e3e8976aad502464091ed7b4eed94369d312b2b88956886d6582fa6cd7b5c
DIR="$HOME/Library/Application Support/hpfnkeys"; BIN="$DIR/hpfnkeysd"
PL="$HOME/Library/LaunchAgents/org.hp.hpfnkeys.plist"; LOG="$HOME/Library/Logs/hpfnkeysd.log"
DOM="gui/$(id -u)"
[ "$(id -u)" -ne 0 ] || { echo "run as your normal user, not with sudo"; exit 1; }
launchctl bootout "$DOM/org.hp.hpfnkeys" 2>/dev/null || true
if [ "${1:-}" = "--remove" ]; then
  rm -f "$PL" "$BIN"; echo "removed (state files left in $DIR; delete the folder if you like)"
  echo "Also remove hpfnkeysd from System Settings > Privacy & Security > Accessibility."
  exit 0
fi
[ "$(shasum -a 256 "$HERE/bin/hpfnkeysd" | cut -d' ' -f1)" = "$WANT" ] || { echo "bin/hpfnkeysd sha256 mismatch"; exit 1; }
mkdir -p "$DIR" "$HOME/Library/LaunchAgents" "$HOME/Library/Logs"
install -m 755 "$HERE/bin/hpfnkeysd" "$BIN"
EXTRA=""; [ "${1:-}" = "--airplane" ] && EXTRA="<string>--airplane</string>"
cat > "$PL" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.hpfnkeys</string>
  <key>ProgramArguments</key><array><string>$BIN</string>$EXTRA</array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOG</string>
  <key>StandardErrorPath</key><string>$LOG</string>
</dict></plist>
PL
plutil -lint "$PL"
launchctl bootstrap "$DOM" "$PL"
sleep 1; tail -5 "$LOG"
cat <<EOF

Installed. Allow the key tap (needed to catch and swallow F20):
  System Settings > Privacy & Security > Accessibility > + > Cmd+Shift+G >
  $BIN
then: launchctl kickstart -k $DOM/org.hp.hpfnkeys
The MIC MUTE key works once SSDT-HPFNKEYS is installed and you rebooted (install-ssdt.sh).
Test without the key: "$BIN" --mic-toggle  (twice to undo)
EOF
