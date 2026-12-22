#!/bin/bash
# CoreMonitor 1.3.0: moves the "HP 5MP HD" virtual camera from HP5MPHD.app into CoreMonitor and removes HP5MPHD.
# Run as your normal user (it calls sudo itself):  bash migrate-camera.sh
# Rollback: sudo bash rollback.sh (restores CoreMonitor 1.2.1), then reinstall HP5MPHD with
#           cd ~/hackintosh/usb/webcam-hd-20261221 && ./install.sh
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(id -u)" != 0 ] || { echo "Run as your normal user, not with sudo."; exit 1; }
OLD_APP=/Applications/HP5MPHD.app
OLD_LABEL=com.hp5mphd.vcam
OLD_PREFS="$HOME/Library/Containers/$OLD_LABEL/Data/Library/Preferences/$OLD_LABEL.plist"
NEW_EXT=local.hp.CoreMonitor.camera
CM=/Applications/CoreMonitor.app/Contents/MacOS/CoreMonitor

echo "1/6 copying camera settings from HP5MPHD to CoreMonitor"
if [ -f "$OLD_PREFS" ]; then
  /usr/bin/python3 -I - "$OLD_PREFS" <<'PY'
import plistlib, subprocess, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
for k in ("sharpness","sharpRadius","noiseReduction","noiseLevel","lanczos","batterySaver","renderer","forcedMode"):
    if k not in d: continue
    v = d[k]
    if isinstance(v, bool): t, s = "-bool", "true" if v else "false"
    elif isinstance(v, int): t, s = "-int", str(v)
    elif isinstance(v, float): t, s = "-float", repr(v)
    else:
        try: t, s = "-float", repr(float(v))
        except ValueError: t, s = "-string", str(v)
    subprocess.run(["defaults", "write", "local.hp.CoreMonitor", k, t, s], check=True)
    print("   ", k, s)
PY
fi

echo "2/6 stopping HP5MPHD and deactivating its camera extension"
launchctl bootout "gui/$(id -u)/$OLD_LABEL" 2>/dev/null || true
rm -f "$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
pkill -f "$OLD_APP/Contents/MacOS/HP5MPHD" 2>/dev/null || true
[ -x "$OLD_APP/Contents/MacOS/HP5MPHD" ] && "$OLD_APP/Contents/MacOS/HP5MPHD" --deactivate || true

echo "3/6 installing CoreMonitor 1.3.0 (sudo; re-pins the helper client requirement)"
sudo bash "$HERE/install.sh" || { echo "install.sh failed - stopping"; exit 1; }

echo "4/6 activating the camera extension from CoreMonitor"
"$CM" --camera-activate || echo "   activation reported an error (see above)"

echo "5/6 granting CoreMonitor camera access (this machine's TCC denies prompts for ad-hoc apps)"
DB="$HOME/Library/Application Support/com.apple.TCC/TCC.db"
REQ=$(mktemp); echo 'identifier "local.hp.CoreMonitor"' | csreq -r- -b "$REQ"; HEX=$(xxd -p "$REQ" | tr -d '\n'); rm -f "$REQ"
sqlite3 "$DB" "DELETE FROM access WHERE service='kTCCServiceCamera' AND client='local.hp.CoreMonitor';
INSERT INTO access (service,client,client_type,auth_value,auth_reason,auth_version,csreq,flags,last_modified)
VALUES ('kTCCServiceCamera','local.hp.CoreMonitor',0,2,3,1,X'$HEX',0,CAST(strftime('%s','now') AS INTEGER));"
killall tccd 2>/dev/null || true
pkill -x CoreMonitor 2>/dev/null; sleep 1; open /Applications/CoreMonitor.app

echo "6/6 removing HP5MPHD.app and its permission entry (sudo)"
sudo rm -rf "$OLD_APP"
tccutil reset Camera "$OLD_LABEL" >/dev/null 2>&1 || true
sleep 3
systemextensionsctl list 2>/dev/null | grep -E "hp5mphd|$NEW_EXT" | grep -v uninstall
echo "Done. Quit (Cmd+Q) and reopen apps that use the camera, then pick \"HP 5MP HD\"."
