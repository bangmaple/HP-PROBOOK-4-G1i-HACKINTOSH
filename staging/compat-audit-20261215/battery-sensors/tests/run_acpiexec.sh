#!/usr/bin/env bash
# Offline test of SSDT-HPBATS with ACPICA 20160930 (macOS AppleACPIPlatform's version).
# Loads: EFI/OC DSDT.aml (read-only copy) + firmware SSDTs + the EFI SSDTs enabled today + SSDT-HPBATS
# (+ emulator-only SSDT-TEST-BATSET). Runs twice: as Darwin and as non-Darwin (gate check).
set -u
H=$HOME/hackintosh; D=$(cd "$(dirname "$0")/.." && pwd)
AE=${AE:-$H/downloads/acpica-2016/acpica-R09_30_16/generate/unix/bin/acpiexec}
IASL=${IASL:-$HOME/src/maciasl-dl/bin/iasl}
EFI_ACPI=${EFI_ACPI:-/Volumes/OCBOOT/EFI/OC/ACPI}
SCR=$(mktemp -d "${TMPDIR:-/tmp}/hpbats.XXXX"); cd "$SCR" || exit 1
"$IASL" -p "$SCR/SSDT-TEST-BATSET" "$D/tests/SSDT-TEST-BATSET.dsl" >/dev/null || exit 1
cp "$EFI_ACPI/DSDT.aml" dsdt.aml
for f in "$H"/acpi-dump/dsl/ssdt*.aml; do cp "$f" .; done
for f in SSDT-PLUG-ALT SSDT-EC SSDT-RTCAWAC SSDT-USBX SSDT-XOSI SSDT-PNLF SSDT-ALS0 SSDT-PC02-OFF SSDT-DEEPIDLE SSDT-HPECWAKE; do
  cp "$EFI_ACPI/$f.aml" "z-$f.aml"; done
cp "$D/SSDT-HPBATS.aml" z-SSDT-HPBATS.aml
mv SSDT-TEST-BATSET.aml zz-SSDT-TEST-BATSET.aml
for MODE in darwin other; do
  C=""; [ $MODE = darwin ] && C="osi install Darwin;"
  C="$C eval \\_SB.BAT0.CBIS; eval \\_SB.BAT0.CBSS; eval \\TSET; eval \\_SB.BAT0.CBIS; eval \\_SB.BAT0.CBSS"
  perl -e 'alarm 120; exec @ARGV' "$AE" -b "$C" dsdt.aml ssdt*.aml z-*.aml zz-*.aml > run-$MODE.log 2>&1
  echo "== $MODE (log $SCR/run-$MODE.log)"
  echo "   errors: $(grep -cE 'ACPI Error|Firmware Error' run-$MODE.log)  exceptions: $(grep -c 'ACPI Exception' run-$MODE.log)"
  grep -E 'HPBATS|BAT0\.CB|AE_ALREADY|AE_NOT_FOUND.*(CBT|BDAT|BSEL|CBIS|CBSS)' run-$MODE.log | sort | uniq -c | head
  awk '/^Evaluating/{p=1} p&&/(Evaluating|0x[0-9A-Fa-f]+|Package)/{print "   "$0} /^- /{p=0}' run-$MODE.log | grep -E "Evaluating .*BAT0|\[(Integer|0x)" | head -30
done
