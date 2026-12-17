#!/bin/bash
# CoreMonitor 1.1.0 + privileged helper installer.  Run:  sudo bash install.sh
# Installs: /Applications/CoreMonitor.app, /Library/PrivilegedHelperTools/local.hp.coremonitor.helper,
#           /Library/LaunchDaemons/local.hp.coremonitor.helper.plist, client requirement (cdhash pin),
#           patched /usr/local/bin/xegfx-hp-tune.sh (defers to the helper while it owns the knobs).
# Does NOT install the ThinkBookHWPFix 1.2.0 kext (kext/ - goes into OCBOOT EFI/OCXE + EFI/OC Kexts, separate step).
# Does NOT change Low Power Mode, boot-args, NVRAM or config.plist.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(id -u)" = 0 ] || { echo "run with sudo: sudo bash $0"; exit 1; }
USER_NAME="${SUDO_USER:-$(stat -f %Su /dev/console)}"
TS=$(date +%Y%m%d-%H%M%S)
SUP="/Library/Application Support/CoreMonitor"
BK="$SUP/backup"
APP_SRC="$HERE/CoreMonitor.app"
HELPER_SRC="$APP_SRC/Contents/Library/LaunchServices/local.hp.coremonitor.helper"
PLIST_SRC="$APP_SRC/Contents/Resources/local.hp.coremonitor.helper.plist"
HELPER=/Library/PrivilegedHelperTools/local.hp.coremonitor.helper
PLIST=/Library/LaunchDaemons/local.hp.coremonitor.helper.plist
TUNE=/usr/local/bin/xegfx-hp-tune.sh
TUNE_ORIG_SHA=82e5b8cbb0bdb3bffe7caa40a99c4d6e92e33da713c475b84a3150abd79a7235
TUNE_NEW_SHA=f677f88519e4a293437880eb99cbe0082a44987466af2022684cd4eb3e64cd18

echo "== verifying staged files (SHA256SUMS)"
( cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet ) || { echo "SHA256SUMS mismatch - aborting"; exit 1; }
codesign --verify --strict --deep "$APP_SRC"

mkdir -p "$BK"; chmod 755 "$SUP" "$BK"

echo "== stopping CoreMonitor"
pkill -x CoreMonitor 2>/dev/null || true
sleep 1

if [ -d /Applications/CoreMonitor.app ]; then
  echo "== backing up current /Applications/CoreMonitor.app -> $BK/CoreMonitor-$TS.app"
  ditto /Applications/CoreMonitor.app "$BK/CoreMonitor-$TS.app"
fi

echo "== installing app"
rm -rf /Applications/CoreMonitor.app
ditto "$APP_SRC" /Applications/CoreMonitor.app
chown -R "$USER_NAME":staff /Applications/CoreMonitor.app 2>/dev/null || true
xattr -dr com.apple.quarantine /Applications/CoreMonitor.app 2>/dev/null || true

echo "== client requirement (only this exact app build may talk to the helper)"
CDH=$(codesign -dvvv /Applications/CoreMonitor.app 2>&1 | sed -n 's/^CDHash=//p')
[ -n "$CDH" ] || { echo "could not read the app cdhash"; exit 1; }
printf 'identifier "local.hp.CoreMonitor" and cdhash H"%s"\n' "$CDH" > "$SUP/client-requirement.tmp"
chown root:wheel "$SUP/client-requirement.tmp"; chmod 644 "$SUP/client-requirement.tmp"
mv -f "$SUP/client-requirement.tmp" "$SUP/client-requirement"
echo "   $(cat "$SUP/client-requirement")"

echo "== patched xegfx-hp-tune.sh (defers EPP / GT floor / Low Power Mode to the helper while it owns them)"
TUNE_OK=0
if [ -f "$TUNE" ]; then
  CUR=$(shasum -a 256 "$TUNE" | cut -d' ' -f1)
  if [ "$CUR" = "$TUNE_NEW_SHA" ]; then
    echo "   already patched"; TUNE_OK=1
  elif [ "$CUR" = "$TUNE_ORIG_SHA" ]; then
    cp -p "$TUNE" "$BK/xegfx-hp-tune.sh.$TS"
    install -o root -g wheel -m 755 "$HERE/src/tune/xegfx-hp-tune.sh" "$TUNE.new"
    mv -f "$TUNE.new" "$TUNE"      # new inode: the running bash keeps reading the old file until restarted
    echo "   installed (backup $BK/xegfx-hp-tune.sh.$TS)"; TUNE_OK=1
  else
    echo "   WARNING: $TUNE has unknown sha $CUR - NOT patched."
    echo "   It would re-assert its own EPP/GT floor every 30 s and fight the helper. Merge src/tune/xegfx-hp-tune.sh by hand."
  fi
fi

echo "== privileged helper"
launchctl bootout system/local.hp.coremonitor.helper 2>/dev/null || true
install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 "$HELPER_SRC" "$HELPER"
install -o root -g wheel -m 644 "$PLIST_SRC" "$PLIST"
mkdir -p /Library/Logs/CoreMonitor
# owner flag before the tune daemon restarts, so its new code defers from its first line
: > "$SUP/owns-cpu-gpu"; chmod 644 "$SUP/owns-cpu-gpu"
launchctl bootstrap system "$PLIST"
sleep 1
launchctl print system/local.hp.coremonitor.helper >/dev/null && echo "   helper running"

if [ "$TUNE_OK" = 1 ] && launchctl print system/org.hp.xegfx-tune >/dev/null 2>&1; then
  echo "== restarting org.hp.xegfx-tune with the patched script"
  launchctl kickstart -k system/org.hp.xegfx-tune || true
fi

echo "== starting CoreMonitor for $USER_NAME"
sudo -u "$USER_NAME" open /Applications/CoreMonitor.app || true
sleep 7
echo
echo "helper log:"; tail -5 /Library/Logs/CoreMonitor/helper.log 2>/dev/null || true
echo
echo "Done. Defaults: AC = battery = Max Performance (EPP 0, PL1/PL2 1024 W, full turbo, GPU floor 1800 MHz),"
echo "BD PROCHOT enabled, Low Power Mode unchanged (off). Open CoreMonitor > Performance... to check."
echo "Kext ThinkBookHWPFix 1.2.0 (PL3/PL4/BD PROCHOT) is in kext/ - install into OCBOOT separately, one change per boot."
echo "Undo: sudo bash $HERE/uninstall.sh"
