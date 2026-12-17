#!/usr/bin/env bash
# Offline proof for E3 with ACPICA 20160930 acpiexec built from
# ~/hackintosh/src/pciroot-errfix/acpica-2016 (= acpi-errfix tree + acpica-2016-pciroot.patch):
#   -em                 grouped module-level code (as AppleACPIPlatform: "Executed N blocks" once)
#   AE_APPLE_PCIDEF=1   keep ACPICA's default PCI_Config handler at \ (as AppleACPIPlatform),
#                       instead of acpiexec's override, so AcpiEvPciConfigRegionSetup runs
#   AE_TRACE_PCIROOT=1  print every root-bridge handler install attempt and the node type
#   -fi init           \CRFP=1 \CWFC=1 (CNVi present, as on this machine; acpiexec NVS reads 0)
# usage: run_pciroot.sh DSDT.aml [init-file]     (read-only on inputs; works in a temp dir)
set -u
H=$HOME/hackintosh
DSDT=$(cd "$(dirname "$1")" && pwd)/$(basename "$1"); I=${2:-$(dirname "$0")/init-cnvi.txt}; INIT=$(cd "$(dirname "$I")" && pwd)/$(basename "$I")
AE=${AE:-$H/src/pciroot-errfix/acpica-2016/generate/unix/bin/acpiexec}
EFI_ACPI=${EFI_ACPI:-/Volumes/OCBOOT/EFI/OC/ACPI}
SCR=$(mktemp -d "${TMPDIR:-/tmp}/pciroot.XXXX") && cp "$DSDT" "$SCR/dsdt.aml" && cd "$SCR" || exit 1
for f in "$H"/acpi-dump/dsl/ssdt*.aml; do cp "$f" .; done
cp "$H/usb/acpi-opt-20261215/C2-rtd3-errfix/ssdt10-patched.aml" ssdt10.aml
for f in SSDT-PLUG-ALT SSDT-EC SSDT-RTCAWAC SSDT-USBX SSDT-XOSI SSDT-PNLF SSDT-ALS0 SSDT-PC02-OFF \
         SSDT-DEEPIDLE SSDT-HPECWAKE SSDT-HPFNKEYS SSDT-LPSSD3 SSDT-HPBATS SSDT-ECREG SSDT-GPEMLC; do
  cp "$EFI_ACPI/$f.aml" "z-$f.aml" 2>/dev/null || cp "$H/usb/acpi-errfix-20261215/"E*/"$f.aml" "z-$f.aml"
done
AE_APPLE_EC8=1 AE_OSI_DARWIN=1 AE_APPLE_PCIDEF=1 AE_TRACE_PCIROOT=1 perl -e 'alarm 120; exec @ARGV' \
  "$AE" -em -fi "$INIT" -b "eval \\_SB.PC00.CNVW._ADR;eval \\_SB.PC00.CNVW.BASE;eval \\_SB.PC00.MC.PXBR;eval \\_SB.PC00.THC0.VDID" \
  dsdt.aml $(ls ssdt*.aml z-*.aml) > run.log 2>&1
echo "== $(shasum -a 256 dsdt.aml | cut -c1-16) dsdt, init $(tr '\n' ' ' < "$INIT"): $SCR/run.log"
grep -E 'PCIROOT-TRACE|ACPI (Error|Exception|Warning)|module-level' run.log
grep -A2 -E '^Evaluating' run.log | grep -E '^Evaluating|Integer|failed|Could not' | paste - - | sed 's/^/   /'
echo "-- totals: $(grep -cE 'ACPI Error|Firmware Error' run.log) errors, $(grep -c 'ACPI Exception' run.log) exceptions, $(grep -c 'ACPI Warning' run.log) warnings"
