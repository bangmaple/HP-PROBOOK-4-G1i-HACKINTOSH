#!/bin/zsh
# fan-curve-20261219 uninstall (user).  First, while 1.2.0 is still loaded:  sudo sysctl debug.hpfan.mode=0   (AFAN = 0)
# Then: zsh uninstall.sh   -> restores the newest installed-backup-<P>-*/SMCHPSensors.kext, removes SSDT-HPFANTBL (file +
# ACPI/Add entry), sets smchpfan=1 (monitor) if it was 7/8.  Config backup first, ocvalidate after.  Takes effect next boot.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
P=${PROFILE:-OCXE}; EFI=${EFI:-/Volumes/OCBOOT/EFI/$P}; CFG=$EFI/config.plist; TS=$(date +%Y%m%d-%H%M%S)
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
B=$(ls -d "$HERE"/installed-backup-$P-* 2>/dev/null | tail -1) || true
[ -n "$B" ] && [ -d "$B/SMCHPSensors.kext" ] || { echo "no installed-backup-$P-* here"; exit 1; }
af=$(sysctl -n debug.hpfan.status 2>/dev/null | sed -n 's/.*table \([0-9]\) (AFAN 0x\([0-9a-f]*\).*/\1 \2/p')
[ -n "$af" ] && [ "${af%% *}" != 0 ] && { echo "fan table is still $af: run 'sudo sysctl debug.hpfan.mode=0' first"; exit 1; }
mkdir -p "$HOME/hackintosh/backups"; cp "$CFG" "$HOME/hackintosh/backups/config-$P-fancurve-uninst-$TS.plist"
rm -rf "$EFI/Kexts/SMCHPSensors.kext"; ditto "$B/SMCHPSensors.kext" "$EFI/Kexts/SMCHPSensors.kext"; rm -f "$EFI/ACPI/SSDT-HPFANTBL.aml"
python3 -I - "$CFG" <<'PY'
import plistlib, sys
p = sys.argv[1]; c = plistlib.load(open(p, 'rb'))
c['ACPI']['Add'] = [a for a in c['ACPI']['Add'] if a['Path'] != 'SSDT-HPFANTBL.aml']
g = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
g['boot-args'] = ' '.join('smchpfan=1' if a in ('smchpfan=7', 'smchpfan=8') else a for a in g.get('boot-args', '').split())
plistlib.dump(c, open(p, 'wb')); print('fan args:', [a for a in g['boot-args'].split() if 'smchpfan' in a])
PY
echo "restored $(shasum -a 256 $EFI/Kexts/SMCHPSensors.kext/Contents/MacOS/SMCHPSensors | cut -c1-8) from $B; SSDT-HPFANTBL removed"
"$OCV" "$CFG" | tail -1
