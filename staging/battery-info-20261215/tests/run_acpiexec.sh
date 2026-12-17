#!/usr/bin/env bash
# Offline test of SSDT-HPBATS v3 with ACPICA 20160930 acpiexec (macOS AppleACPIPlatform's ACPICA).
# Table set = live EFI/OC: DSDT.aml (E1/E2 baked in) + firmware SSDTs (ssdt10 = C2-patched, as the OC
# patch does) + every SSDT enabled in EFI/OC/config.plist, with SSDT-HPBATS replaced by the staged v3,
# + emulator-only tests/SSDT-TEST-BATSET (fake EC values). Runs as Darwin and as non-Darwin.
# Read-only on all sources; works in a temp dir.  Usage: bash tests/run_acpiexec.sh [aml]
set -u
H=$HOME/hackintosh; D=$(cd "$(dirname "$0")/.." && pwd)
AE=${AE:-$H/src/acpi-errfix/acpica-2016/generate/unix/bin/acpiexec}
IASL=${IASL:-$H/src/battery-info/acpica-2016/generate/unix/bin/iasl}
EFI=${EFI:-/Volumes/OCBOOT/EFI/OC}
AML=${1:-$D/SSDT-HPBATS.aml}
SCR=$(mktemp -d "${TMPDIR:-/tmp}/hpbats3.XXXX"); cd "$SCR" || exit 1
"$IASL" -p "$SCR/SSDT-TEST-BATSET" "$D/tests/SSDT-TEST-BATSET.dsl" >/dev/null || { echo "iasl failed"; exit 1; }
cp "$EFI/ACPI/DSDT.aml" dsdt.aml
for f in "$H"/acpi-dump/dsl/ssdt*.aml; do cp "$f" .; done
cp "$H/usb/acpi-opt-20261215/C2-rtd3-errfix/ssdt10-patched.aml" ssdt10.aml
python3 -I - "$EFI/config.plist" > enabled.txt <<'PY'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], 'rb'))
for a in d['ACPI']['Add']:
    if a.get('Enabled') and a['Path'].startswith('SSDT-'): print(a['Path'])
PY
while read -r f; do
  if [ "$f" = SSDT-HPBATS.aml ]; then cp "$AML" "z-$f"; else cp "$EFI/ACPI/$f" "z-$f"; fi
done < enabled.txt
grep -q SSDT-HPBATS enabled.txt || cp "$AML" z-SSDT-HPBATS.aml
mv SSDT-TEST-BATSET.aml zz-SSDT-TEST-BATSET.aml
echo "tables: dsdt + $(ls ssdt*.aml | wc -l | tr -d ' ') firmware SSDTs + $(ls z-*.aml | tr '\n' ' ')"
for MODE in darwin other; do
  C=""; [ $MODE = darwin ] && C="osi install Darwin;"
  C="$C eval \\_SB.BAT0._BIX; eval \\TSET; eval \\_SB.BTIX 0; eval \\_SB.BAT0._BIX; eval \\_SB.BAT0._BIX; eval \\_SB.BAT1._BIX; eval \\_SB.BAT0.CBIS; eval \\_SB.BAT0.CBSS; eval \\TSTR; eval \\_SB.AC.ACWT; eval \\TCHG"
  perl -e 'alarm 180; exec @ARGV' "$AE" -b "$C" dsdt.aml ssdt*.aml z-*.aml zz-*.aml > run-$MODE.log 2>&1
  echo "== $MODE (full log $SCR/run-$MODE.log)"
  echo "   load/exec errors: $(grep -cE 'ACPI Error|Firmware Error' run-$MODE.log)  exceptions: $(grep -c 'ACPI Exception' run-$MODE.log)"
  grep -E 'ACPI Error|ACPI Exception|Firmware Error' run-$MODE.log | sort | uniq -c | head -12
done
echo "logs in $SCR"
