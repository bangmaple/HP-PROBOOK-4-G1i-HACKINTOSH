#!/bin/bash
# Install/uninstall the boot-time XeGfx tuning daemon.   sudo bash install-tune.sh [--remove]
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
BIN=/usr/local/bin/xegfx-hp-tune.sh
PL=/Library/LaunchDaemons/org.hp.xegfx-tune.plist
if [ "${1:-}" = "--remove" ]; then
  launchctl bootout system "$PL" 2>/dev/null || true
  rm -f "$PL" "$BIN" /private/tmp/xemtl-ws-nowait /private/tmp/xemtl-sync-app-surf
  chmod 755 /Library/GPUBundles/xemtl/spvcache
  pmset -b lowpowermode 0
  pmset -a disablesleep 0
  echo "Removed. Reboot to return to the previous behaviour."; exit 0
fi
mkdir -p /usr/local/bin
install -o root -g wheel -m 755 "$HERE/xegfx-hp-tune.sh" "$BIN"
cat > "$PL" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.xegfx-tune</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
  <key>ProcessType</key><string>Interactive</string>
</dict></plist>
EOF
chown root:wheel "$PL"; chmod 644 "$PL"; plutil -lint "$PL"
launchctl bootout system "$PL" 2>/dev/null || true
launchctl bootstrap system "$PL"
# CPU battery profile: macOS Low Power Mode per power source (powerd switches it natively).
# XCPM then caps the CPU at CPUFriendDataProvider's LPM ratio (2.8 GHz) and uses the LPM EPP;
# on AC the full HWP/turbo profile (5.1 GHz) stays.
pmset -b lowpowermode 1
pmset -c lowpowermode 0
echo "pmset: battery lowpowermode=$(pmset -g custom | awk '/Battery Power/{b=1} /AC Power/{b=0} b&&/lowpowermode/{print $2}') ac lowpowermode=$(pmset -g custom | awk '/AC Power/{a=1} a&&/lowpowermode/{print $2}')"
# No system sleep: firmware is S0ix-only and the XeGfx 0.0.44 stack has no suspend/resume
# (Honor: XeGfxFramebuffer::setPowerState is a no-op). Values from HONOR / samwu07 / S0ixStandby;
# disablesleep 1 also stops lid-close (clamshell) sleep. Display sleep keeps working.
pmset -a sleep 0 hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0
[ -f /var/db/xegfx/sleep-enabled ] || pmset -a disablesleep 1   # the daemon re-decides per boot
pmset -a womp 0   # no wake-on-LAN (report step 0)
pmset -b displaysleep 5; pmset -c displaysleep 10
rm -f /var/vm/sleepimage
echo "pmset: sleep disabled ($(pmset -g | awk '/SleepDisabled/{print "SleepDisabled="$2}')), displaysleep battery 5 / AC 10 min"
sleep 2; tail -3 /var/db/xegfx/hp-tune.log
echo "Installed and applied now. Reboot once so WindowServer starts with the flags in place."
