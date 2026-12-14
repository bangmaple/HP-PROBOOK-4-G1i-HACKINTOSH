#!/bin/bash
# ThinkBookHWPFix (Arrow Lake-H XCPM HWP unit scaling) + PROCHOT/limit telemetry, into EFI/OCXE.
#   bash install-hwpfix.sh        add/enable    |    bash install-hwpfix.sh --off   disable
# Live: sysctl debug.arlhwp  (and sudo sysctl debug.arlhwp.enable=0 to pass through).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; HP="$HERE/../.."; D=/Volumes/OCBOOT/EFI/OCXE
[ -f "$D/config.plist" ] || { echo "OCBOOT not mounted" >&2; exit 1; }
cp "$D/config.plist" "$HP/backups/config-OCXE-prehwp-$(date +%Y%m%d-%H%M%S).plist"
ON=1; [ "${1:-}" = --off ] && ON=0
if [ $ON = 1 ]; then rm -rf "$D/Kexts/ThinkBookHWPFix.kext"; cp -R "$HERE/ThinkBookHWPFix.kext" "$D/Kexts/"; fi
python3 -I - "$D/config.plist" $ON <<'PY'
import plistlib, sys
p, on = sys.argv[1], sys.argv[2] == '1'
c = plistlib.load(open(p, 'rb')); add = c['Kernel']['Add']
e = next((k for k in add if k['BundlePath'] == 'ThinkBookHWPFix.kext'), None)
if e is None:
    e = {'Arch': 'x86_64', 'BundlePath': 'ThinkBookHWPFix.kext', 'Comment': 'Arrow Lake-H HWP scaling + PROCHOT telemetry',
         'Enabled': on, 'ExecutablePath': 'Contents/MacOS/ThinkBookHWPFix', 'MaxKernel': '', 'MinKernel': '25.0.0',
         'PlistPath': 'Contents/Info.plist'}
    after = max(i for i, k in enumerate(add) if k['BundlePath'] in ('Lilu.kext', 'CPUFriend.kext', 'CPUFriendDataProvider.kext'))
    add.insert(after + 1, e)
e['Enabled'] = on
plistlib.dump(c, open(p, 'wb')); print('ThinkBookHWPFix enabled =', on)
PY
"$HP/tools/oc/x/Utilities/ocvalidate/ocvalidate" "$D/config.plist" | tail -1
