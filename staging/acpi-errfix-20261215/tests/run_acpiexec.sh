#!/usr/bin/env bash
# Offline check with ACPICA 20160930 acpiexec (macOS AppleACPIPlatform's ACPICA),
# built from ~/hackintosh/src/acpi-errfix/acpica-2016 with tests/acpica-2016-emulation.patch:
#   AE_APPLE_EC8=1   EC field units > 8 bits fail with AE_BAD_PARAMETER "Returned by Handler
#                    for [EmbeddedControl]" (= AppleACPIEC before ECEnabler routes it)
#   AE_OSI_DARWIN=1  _OSI ("Darwin") is true from table load on (as on macOS)
# Read-only on all sources; works in a temp dir.
#   bash run_acpiexec.sh <set> [extra acpiexec -b commands]
#   sets: base = live EFI/OC ACPI set (enabled SSDTs) + C2-patched PLT_RTD3 (= current boot)
#         e1   = base + E1 (DSDT ECRI->XTLB + SSDT-ECREG)
#         e2   = base + E2 (DSDT GPE If->Scope + SSDT-GPEMLC)
#         new  = base + E1 + E2
#         gp1e = new + y-SSDT-TEST-GP1E (sets \GP1E=1 before SSDT-GPEMLC's module code)
#         tecr = new + zz-SSDT-TEST-ECREG, without AE_APPLE_EC8 (XTLB vs ITLB on BFC values)
#         survey = new with AE_APPLE_EC8=2 (lists every >8-bit EC access instead of failing);
#                  OSI=0 runs it without Darwin (shows ITLB/PRIT still run on other OSes)
set -u
SET=${1:-base}; EXTRA=${2:-}
H=$HOME/hackintosh
FIX=$H/usb/acpi-errfix-20261215
AE=${AE:-$H/src/acpi-errfix/acpica-2016/generate/unix/bin/acpiexec}
EFI_ACPI=${EFI_ACPI:-/Volumes/OCBOOT/EFI/OC/ACPI}
SCR=$(mktemp -d "${TMPDIR:-/tmp}/acpierrfix-$SET.XXXX") && cd "$SCR" || exit 1
cp "$EFI_ACPI/DSDT.aml" dsdt.aml
for f in "$H"/acpi-dump/dsl/ssdt*.aml; do cp "$f" .; done
cp "$H/usb/acpi-opt-20261215/C2-rtd3-errfix/ssdt10-patched.aml" ssdt10.aml   # C2 (installed)
# EFI SSDTs enabled in EFI/OC config.plist (2026-12-15 14:25 boot)
for f in SSDT-PLUG-ALT SSDT-EC SSDT-RTCAWAC SSDT-USBX SSDT-XOSI SSDT-PNLF SSDT-ALS0 SSDT-PC02-OFF \
         SSDT-DEEPIDLE SSDT-HPECWAKE SSDT-HPFNKEYS SSDT-LPSSD3 SSDT-HPBATS; do
  cp "$EFI_ACPI/$f.aml" "z-$f.aml"
done
fixes=()
case $SET in
  base) ;;
  e1) fixes=(E1) ;;
  e2) fixes=(E2) ;;
  new|gp1e|tecr|survey) fixes=(E1 E2) ;;
  *) echo "unknown set $SET"; exit 2 ;;
esac
if [ ${#fixes[@]} -gt 0 ]; then
  args=(); for x in "${fixes[@]}"; do args+=(--fix "$x"); done
  python3 -I "$FIX/tools/dsdt_errfix.py" dsdt.aml dsdt-fixed.aml "${args[@]}" >/dev/null || exit 3
  mv dsdt-fixed.aml dsdt.aml
  for x in "${fixes[@]}"; do
    [ "$x" = E1 ] && cp "$FIX/E1-ec-reg/SSDT-ECREG.aml" z-SSDT-ECREG.aml
    [ "$x" = E2 ] && cp "$FIX/E2-gpe-mlc/SSDT-GPEMLC.aml" z-SSDT-GPEMLC.aml
  done
fi
[ "$SET" = gp1e ] && cp "$FIX/tests/SSDT-TEST-GP1E.aml" y-SSDT-TEST-GP1E.aml
[ "$SET" = tecr ] && cp "$FIX/tests/SSDT-TEST-ECREG.aml" zz-SSDT-TEST-ECREG.aml
EC8=1; [ "$SET" = tecr ] && EC8=; [ "$SET" = survey ] && EC8=2
OSI=${OSI:-1}; [ "$OSI" = 1 ] || OSI=
CMDS="eval \\_SB.PC00.LPCB.EC0.ECRG"
[ -n "$EXTRA" ] && CMDS="$CMDS;$EXTRA"
env ${EC8:+AE_APPLE_EC8=$EC8} ${OSI:+AE_OSI_DARWIN=1} perl -e 'alarm 120; exec @ARGV' "$AE" -b "$CMDS" dsdt.aml $(ls ssdt*.aml y-*.aml z-*.aml zz-*.aml 2>/dev/null) > run.log 2>&1
echo "== set $SET ($(shasum -a 256 dsdt.aml | cut -c1-16) dsdt): log $SCR/run.log"
grep -E 'ACPI (Error|Exception|Warning)|Firmware Error' run.log | sed 's/(Node 0x[0-9a-f]*)//' | sort | uniq -c | sort -rn
[ "$SET" = survey ] && echo "-- wide EC accesses during init (Darwin=${OSI:-0}): $(grep -c EC8-SURVEY run.log) $(grep EC8-SURVEY run.log | grep -o 'offset 0x[0-9A-F]*' | sort | uniq -c | tr '\n' ' ')"
grep -A3 -E '^Evaluating' run.log | grep -E '^Evaluating|Integer|failed' | paste - - 2>/dev/null | sed 's/^/   /' | head -20
echo "-- totals: $(grep -cE 'ACPI Error|Firmware Error' run.log) errors, $(grep -c 'ACPI Exception' run.log) exceptions, $(grep -c 'ACPI Warning' run.log) warnings"
