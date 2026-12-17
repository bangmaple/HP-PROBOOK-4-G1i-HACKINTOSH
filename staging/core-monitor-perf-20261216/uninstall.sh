#!/bin/bash
# Removes the CoreMonitor helper (and optionally the app) and restores the original xegfx-hp-tune.sh.
#   sudo bash uninstall.sh            # remove helper + 1.1.0 app, restore the previous app (1.0.2) if backed up
#   sudo bash uninstall.sh --keep-app # remove only the helper (app stays; its Performance window shows "helper not installed")
# Live values: BD PROCHOT is re-enabled and max_floor set back to 0; the tune daemon re-applies its own EPP / GT floor /
# Low Power Mode 0. PL1/PL2 stay 1024 W (same as the hphwp_pl1/pl2 boot-args); a PL3/PL4 change lasts until reboot.
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo: sudo bash $0"; exit 1; }
KEEP_APP=0; [ "${1:-}" = "--keep-app" ] && KEEP_APP=1
USER_NAME="${SUDO_USER:-$(stat -f %Su /dev/console)}"
SUP="/Library/Application Support/CoreMonitor"
BK="$SUP/backup"
TUNE=/usr/local/bin/xegfx-hp-tune.sh

echo "== stopping helper (it restores BD PROCHOT on exit)"
launchctl bootout system/local.hp.coremonitor.helper 2>/dev/null || true
rm -f /Library/LaunchDaemons/local.hp.coremonitor.helper.plist /Library/PrivilegedHelperTools/local.hp.coremonitor.helper
rm -f "$SUP/owns-cpu-gpu" "$SUP/client-requirement" "$SUP/profiles.plist" /var/run/coremonitor-helper.state

# exact names only; never debug.arlhwp.*
sysctl -n debug.hphwp.bdprochot >/dev/null 2>&1 && sysctl -w debug.hphwp.bdprochot=1 >/dev/null
sysctl -n debug.hphwp.max_floor >/dev/null 2>&1 && sysctl -w debug.hphwp.max_floor=0 >/dev/null

LAST_TUNE=$(ls -t "$BK"/xegfx-hp-tune.sh.* 2>/dev/null | head -1)
if [ -n "$LAST_TUNE" ]; then
  echo "== restoring $TUNE from $LAST_TUNE"
  install -o root -g wheel -m 755 "$LAST_TUNE" "$TUNE.new" && mv -f "$TUNE.new" "$TUNE"
fi
if launchctl print system/org.hp.xegfx-tune >/dev/null 2>&1; then
  launchctl kickstart -k system/org.hp.xegfx-tune || true
fi

if [ "$KEEP_APP" = 0 ]; then
  pkill -x CoreMonitor 2>/dev/null || true; sleep 1
  rm -rf /Applications/CoreMonitor.app
  LAST_APP=$(ls -td "$BK"/CoreMonitor-*.app 2>/dev/null | head -1)
  if [ -n "$LAST_APP" ]; then
    echo "== restoring previous app from $LAST_APP"
    ditto "$LAST_APP" /Applications/CoreMonitor.app
    chown -R "$USER_NAME":staff /Applications/CoreMonitor.app 2>/dev/null || true
    sudo -u "$USER_NAME" open /Applications/CoreMonitor.app || true
  fi
fi
echo "Done. Logs kept in /Library/Logs/CoreMonitor, backups in $BK."
echo "Low Power Mode is not touched by this script: check with  pmset -g | grep lowpowermode"
