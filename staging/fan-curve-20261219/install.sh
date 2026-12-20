#!/bin/zsh
# fan-curve-20261219 installer (run by the user; OCBOOT needs no sudo).  OCXE only by default (PROFILE=OC to copy later).
#   zsh install.sh status        what is installed, boot-args, live status (no changes)
#   zsh install.sh install       boot A: SMCHPSensors 1.2.0 + SSDT-HPFANTBL into OCXE (backups first, ocvalidate after).
#                                Inert with the current smchpfan=1 (monitor never writes AFAN; it only reads it once).
#   zsh install.sh bootarg <N>   boot B: smchpfan=N in place (7 = EC table 1 when hot, 8 = always, 1 = monitor, 0 = remove)
#   zsh install.sh cli           copy hpfan 1.2.0 to /usr/local/bin (asks for sudo)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
P=${PROFILE:-OCXE}; EFI=${EFI:-/Volumes/OCBOOT/EFI/$P}; CFG=$EFI/config.plist
K=$EFI/Kexts/SMCHPSensors.kext; NEWK=$HERE/smc/SMCHPSensors.kext
SSDT=SSDT-HPFANTBL.aml; NEWA=$HERE/acpi/$SSDT
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
TS=$(date +%Y%m%d-%H%M%S)
sha() { shasum -a 256 "$1" | cut -c1-64; }
want() { awk -v f="$1" '$2==f{print $1}' "$HERE/SHA256SUMS"; }
[ -d "$EFI" ] || { echo "no $EFI (is OCBOOT mounted?)"; exit 1; }
[ "$(sha $NEWK/Contents/MacOS/SMCHPSensors)" = "$(want smc/SMCHPSensors.kext/Contents/MacOS/SMCHPSensors)" ] || { echo "staged kext sha mismatch"; exit 1; }
[ "$(sha $NEWA)" = "$(want acpi/$SSDT)" ] || { echo "staged SSDT sha mismatch"; exit 1; }
backup_cfg() { mkdir -p "$HOME/hackintosh/backups"; cp "$CFG" "$HOME/hackintosh/backups/config-$P-fancurve-$TS.plist"; echo "config backup: ~/hackintosh/backups/config-$P-fancurve-$TS.plist"; }
case "${1:-status}" in
status)
  echo "$P SMCHPSensors: $(sha $K/Contents/MacOS/SMCHPSensors | cut -c1-8) ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' $K/Contents/Info.plist)), staged 1.2.0 $(want smc/SMCHPSensors.kext/Contents/MacOS/SMCHPSensors | cut -c1-8)"
  echo "$P $SSDT: $([ -f $EFI/ACPI/$SSDT ] && sha $EFI/ACPI/$SSDT | cut -c1-8 || echo absent)"
  python3 -I - "$CFG" "$SSDT" <<'PY'
import plistlib, sys
c = plistlib.load(open(sys.argv[1], 'rb'))
print('ACPI/Add entry:', [(a['Path'], a['Enabled']) for a in c['ACPI']['Add'] if a['Path'] == sys.argv[2]] or 'none')
ba = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82'].get('boot-args', '')
print('boot-args %d bytes, fan args: %s' % (len(ba), [a for a in ba.split() if 'smchpfan' in a]))
PY
  echo "live: $(sysctl -n debug.hpfan.status 2>/dev/null | awk -F'|' '{print $2 "|" $NF}' || echo 'no debug.hpfan')" ;;
install)
  B=$HERE/installed-backup-$P-$TS; mkdir -p "$B"; ditto "$K" "$B/SMCHPSensors.kext"; echo "kext backup: $B ($(sha $K/Contents/MacOS/SMCHPSensors | cut -c1-8))"
  backup_cfg
  rm -rf "$K"; ditto "$NEWK" "$K"; cp "$NEWA" "$EFI/ACPI/$SSDT"
  python3 -I - "$CFG" "$SSDT" <<'PY'
import plistlib, sys
p, n = sys.argv[1], sys.argv[2]
c = plistlib.load(open(p, 'rb')); add = c['ACPI']['Add']
if not any(a['Path'] == n for a in add):
    i = next((k + 1 for k, a in enumerate(add) if a['Path'] == 'SSDT-HPFANRD.aml'), len(add))
    add.insert(i, {'Comment': 'HP EC fan table select EC0.AFAN for SMCHPSensors 1.2.0 modes 7/8 (Darwin-gated)', 'Enabled': True, 'Path': n})
plistlib.dump(c, open(p, 'wb')); print('ACPI/Add:', [a['Path'] for a in add if 'FAN' in a['Path']])
PY
  echo "installed SMCHPSensors $(sha $K/Contents/MacOS/SMCHPSensors | cut -c1-8) + $SSDT into $P"
  "$OCV" "$CFG" | tail -1 ;;
bootarg)
  N=${2:?usage: install.sh bootarg <0|1|2|4|5|6|7|8>}
  [[ $N == (0|1|2|4|5|6|7|8) ]] || { echo "N must be 0,1,2,4,5,6,7,8"; exit 2; }
  backup_cfg
  python3 -I - "$CFG" "$N" <<'PY'
import plistlib, sys
p, n = sys.argv[1], sys.argv[2]
c = plistlib.load(open(p, 'rb')); g = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']
old = g.get('boot-args', '').split()
args = [a for a in old if not a.startswith('smchpfan=')]
if n != '0':   # keep the position of an existing smchpfan= (same length, 1023-byte kernel limit)
    i = next((k for k, a in enumerate(old) if a.startswith('smchpfan=')), len(args)); args.insert(i, 'smchpfan=' + n)
new = ' '.join(args)
if len(new) > 1023: sys.exit('boot-args would be %d bytes (XNU keeps 1023): refusing' % len(new))
g['boot-args'] = new
d = c['NVRAM'].setdefault('Delete', {}).setdefault('7C436110-AB2A-4BBB-A880-FE41995C9F82', [])
if 'boot-args' not in d: d.append('boot-args')
plistlib.dump(c, open(p, 'wb')); print('boot-args now %d bytes; fan args: %s' % (len(new), [a for a in args if 'smchpfan' in a]))
PY
  "$OCV" "$CFG" | tail -1; echo "takes effect next boot" ;;
cli) sudo install -m 755 "$HERE/hpfan" /usr/local/bin/hpfan && echo "installed /usr/local/bin/hpfan" ;;
*) sed -n '2,7p' "$0"; exit 2 ;;
esac
