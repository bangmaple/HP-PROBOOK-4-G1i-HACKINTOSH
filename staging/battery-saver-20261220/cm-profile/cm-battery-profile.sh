#!/bin/zsh
# Stage a CoreMonitor battery (dc) profile. Usage: cm-battery-profile.sh saver|balanced|rollback
# Writes NOTHING under /Library. Backs up the live file to ~/hackintosh/backups and prints the sudo lines for you.
set -e
P="/Library/Application Support/CoreMonitor/profiles.plist"
OUT=${0:A:h}/profiles.$1.plist
B=~/hackintosh/backups/coremonitor-profiles-$(date +%Y%m%d-%H%M%S).plist
case $1 in
 saver)    v=(192 20 35 0 800);;     # epp pl1 pl2 turbo gpu_min (gpu_min 800 = RPn)
 balanced) v=(128 45 65 0 1200);;
 rollback) f=$(ls -t ~/hackintosh/backups/coremonitor-profiles-*.plist 2>/dev/null | head -1)
           [[ -n $f ]] || { echo "no backup found"; exit 1; }
           echo "run: sudo cp '$f' '$P' && sudo launchctl kickstart -k system/local.hp.coremonitor.helper"; exit 0;;
 *) echo "usage: $0 saver|balanced|rollback"; exit 1;;
esac
cp "$P" "$B"; cp "$P" "$OUT"
/usr/bin/plutil -replace dc -xml "<dict><key>bdprochot</key><integer>0</integer><key>epp</key><integer>$v[1]</integer><key>gpu_min</key><integer>$v[5]</integer><key>pl1</key><integer>$v[2]</integer><key>pl2</key><integer>$v[3]</integer><key>pl3</key><integer>-1</integer><key>pl4</key><integer>-1</integer><key>preset</key><string>$1</string><key>turbo</key><integer>$v[4]</integer></dict>" "$OUT"
plutil -lint "$OUT"
echo "backup: $B"; echo "staged: $OUT"
echo "apply : sudo cp '$OUT' '$P' && sudo launchctl kickstart -k system/local.hp.coremonitor.helper"
echo "(or set Battery profile in the CoreMonitor app: same result, no sudo)"
