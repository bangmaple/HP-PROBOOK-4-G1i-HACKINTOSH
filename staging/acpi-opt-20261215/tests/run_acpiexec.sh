#!/usr/bin/env bash
# Offline check of the staged ACPI set with ACPICA 20160930 (the interpreter
# macOS AppleACPIPlatform uses). Read-only on every source; works in a temp dir.
#
#   bash run_acpiexec.sh <set> [acpiexec]
#   sets: base   = current EFI/OC ACPI set (as enabled in config.plist)
#         forced = base, PLT_RTD3 with RP01's RTD3 block forced on (reproduces
#                  the boot-log "Scope operator [RP01]" error; NVS is zero in
#                  the emulator, so the real RD3S=1 can't be simulated)
#         new    = base + C2 (patched PLT_RTD3) + C3 (SSDT-LPSSD3) - C1
#                  (no SSDT-MCHC / SSDT-SBUS), GNVS preset by a TEST SSDT
set -u
SET=${1:-base}
AE=${2:-$HOME/hackintosh/downloads/acpica-2016/acpica-R09_30_16/generate/unix/bin/acpiexec}
H=$HOME/hackintosh
OPT=$H/usb/acpi-opt-20261215
EFI_ACPI=${EFI_ACPI:-/Volumes/OCBOOT/EFI/OC/ACPI}
SCR=${TMPDIR:-/tmp}/acpiopt-$SET-$$
mkdir -p "$SCR" && cd "$SCR" || exit 1

cp "$EFI_ACPI/DSDT.aml" dsdt.aml
# firmware SSDTs (the DSDT is replaced by OpenCore; the MADT is not AML)
for f in "$H"/acpi-dump/dsl/ssdt*.aml; do cp "$f" .; done
# EFI SSDTs enabled in config.plist (SSDT-LIDWAKE is disabled there)
for f in SSDT-PLUG-ALT SSDT-EC SSDT-RTCAWAC SSDT-USBX SSDT-XOSI SSDT-PNLF SSDT-ALS0 \
         SSDT-SBUS SSDT-MCHC SSDT-PC02-OFF SSDT-DEEPIDLE SSDT-HPECWAKE; do
  cp "$EFI_ACPI/$f.aml" "z-$f.aml"
done
case $SET in
  base) ;;
  forced) cp "${FORCED:-/private/tmp/claude-501/s/218821274952/scratchpad/ssdt10-forced.aml}" ssdt10.aml ;;
  new)
    cp "$OPT/C2-rtd3-errfix/ssdt10-patched.aml" ssdt10.aml
    rm -f z-SSDT-SBUS.aml z-SSDT-MCHC.aml
    cp "$OPT/tests/SSDT-TEST-NVS.aml" y-SSDT-TEST-NVS.aml   # loads before the z- files
    cp "$OPT/C3-lpss-d3/SSDT-LPSSD3.aml" z-SSDT-LPSSD3.aml ;;
  *) echo "unknown set $SET"; exit 2 ;;
esac

CMDS='osi install Darwin'
[ "$SET" = new ] && CMDS="$CMDS;eval \\TPRE;eval \\TCFG 0xF0000;eval \\_SB.PC00.UA00._INI;eval \\_SB.PC00.SPI0._INI;eval \\TCFG 0xF0000;eval \\TCFG 0xF2000"
CMDS="$CMDS;eval \\_SB.PC00.LPCB.EC._STA;eval \\_SB.PC00.LPCB.ECWK._PRW;eval \\_SB.LPS0;eval \\STAS"
# no -di: _STA/_INI run at init like on macOS; 120 s watchdog
perl -e 'alarm 120; exec @ARGV' "$AE" -b "$CMDS" dsdt.aml $(ls ssdt*.aml y-*.aml z-*.aml 2>/dev/null) > run.log 2>&1
echo "== set $SET: log $SCR/run.log"
grep -E 'ACPI (Error|Exception)|Firmware Error' run.log | grep -v AE_OK | sort | uniq -c | sort -rn | head -20
echo "-- totals: $(grep -cE 'ACPI Error|Firmware Error' run.log) error lines, $(grep -c 'ACPI Exception' run.log) exceptions"
grep -E 'Scope operator|RP01|RP06' run.log | sort | uniq -c | head
grep -A4 -E '^Evaluating' run.log | grep -E 'Evaluating|Integer|Package' | head -40
