#!/usr/bin/env bash
# Offline load test of SSDT-HPFNKEYS with ACPICA 20160930 (macOS AppleACPIPlatform's interpreter):
# the live OCBOOT DSDT + firmware SSDTs + every SSDT enabled in EFI/OC/config.plist + SSDT-HPFNKEYS.
# Read-only on all sources; works in a temp dir.   bash run_acpiexec.sh [darwin|windows] [ssdt.aml]
set -u
OS=${1:-darwin}
H=$HOME/hackintosh; HERE="$(cd "$(dirname "$0")/.." && pwd)"
AE=${AE:-$H/downloads/acpica-2016/acpica-R09_30_16/generate/unix/bin/acpiexec}
EFI=${EFI:-/Volumes/OCBOOT/EFI/OC}
W=${TMPDIR:-/tmp}/hpfnkeys-ae-$$; mkdir -p "$W"; cd "$W" || exit 1
cp "$EFI/ACPI/DSDT.aml" dsdt.aml
for f in "$H"/acpi-dump/dsl/ssdt*.aml; do cp "$f" .; done
for f in $(/usr/bin/python3 -I -c "
import plistlib
p=plistlib.load(open('$EFI/config.plist','rb'))
print(' '.join(a['Path'] for a in p['ACPI']['Add'] if a['Enabled'] and a['Path'].startswith('SSDT')))"); do
  cp "$EFI/ACPI/$f" "z-$f"; done
cp "${2:-$HERE/SSDT-HPFNKEYS.aml}" z-zz-SSDT-HPFNKEYS.aml
C=""; [ "$OS" = darwin ] && C="osi install Darwin;"
C="${C}eval \\_SB.PC00.LPCB.PS2K.RMCF;eval \\_SB.PC00.LPCB.PS2K._HID;eval \\_SB.HIDD._STA"
perl -e 'alarm 120; exec @ARGV' "$AE" -b "$C" dsdt.aml $(ls ssdt*.aml z-*.aml) > run.log 2>&1
echo "== $OS: log $W/run.log; tables: $(ls ssdt*.aml z-*.aml | wc -l | tr -d ' ') SSDTs"
echo "-- errors: $(grep -cE 'ACPI Error|Firmware Error' run.log), exceptions: $(grep -c 'ACPI Exception' run.log)"
grep -E 'HPFNKEY|AE_ALREADY_EXISTS|PS2K' run.log | grep -iE 'error|exception|already' | head
awk '/Evaluating \\_SB.PC00.LPCB.PS2K.RMCF/,/Evaluating \\_SB.PC00.LPCB.PS2K._HID/' run.log | grep -vE '^\s*$' | head -30
