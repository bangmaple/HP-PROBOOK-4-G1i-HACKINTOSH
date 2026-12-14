#!/bin/bash
# HPECWake: EC wakes become silent DarkWakes; full wake only for lid open / power button.
#   bash install-hpecwake.sh        SSDT-HPECWAKE + HPECWake.kext on, SSDT-LIDWAKE off
#   bash install-hpecwake.sh --off  back to SSDT-LIDWAKE (lid wakes through GPE 0x6E again)
# Check after a sleep: ioreg -rn HPECWake | grep -E 'Last|Cycles|Promotions|DarkStays'
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; HP="$HERE/../.."; D=/Volumes/OCBOOT/EFI/OCXE
[ -f "$D/config.plist" ] || { echo "OCBOOT not mounted" >&2; exit 1; }
cp "$D/config.plist" "$HP/backups/config-OCXE-preecwake-$(date +%Y%m%d-%H%M%S).plist"
ON=1; [ "${1:-}" = --off ] && ON=0
if [ $ON = 1 ]; then
  rm -rf "$D/Kexts/HPECWake.kext"; cp -R "$HERE/HPECWake.kext" "$D/Kexts/"
  cp "$HERE/acpi/SSDT-HPECWAKE.aml" "$D/ACPI/"
fi
python3 -I - "$D/config.plist" $ON <<'PY'
import plistlib, sys
p, on = sys.argv[1], sys.argv[2] == '1'
c = plistlib.load(open(p, 'rb'))
acpi = c['ACPI']['Add']
def acpi_entry(path, comment):
    e = next((a for a in acpi if a['Path'] == path), None)
    if e is None:
        e = {'Comment': comment, 'Enabled': False, 'Path': path}; acpi.append(e)
    return e
lid = next((a for a in acpi if a['Path'] == 'SSDT-LIDWAKE.aml'), None)
if lid is not None: lid['Enabled'] = not on
acpi_entry('SSDT-HPECWAKE.aml', 'EC GPE 0x6E on proxy ECWK (HPECWake)')['Enabled'] = on
add = c['Kernel']['Add']
e = next((k for k in add if k['BundlePath'] == 'HPECWake.kext'), None)
if e is None:
    e = {'Arch': 'x86_64', 'BundlePath': 'HPECWake.kext', 'Comment': 'EC wake filter (lid/power button full wake)',
         'Enabled': on, 'ExecutablePath': 'Contents/MacOS/HPECWake', 'MaxKernel': '', 'MinKernel': '',
         'PlistPath': 'Contents/Info.plist'}
    after = max(i for i, k in enumerate(add) if k['BundlePath'] == 'S0ixStandby.kext')
    add.insert(after + 1, e)
e['Enabled'] = on
plistlib.dump(c, open(p, 'wb'))
print('HPECWake + SSDT-HPECWAKE enabled =', on, '| SSDT-LIDWAKE enabled =', (not on) if lid else 'absent')
PY
"$HP/tools/oc/x/Utilities/ocvalidate/ocvalidate" "$D/config.plist" | tail -1
