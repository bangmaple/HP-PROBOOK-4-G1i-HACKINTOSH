#!/bin/zsh
# Read-only check after booting with SSDT-HPBATS enabled.
echo "== AppleSmartBattery Temperature (deci-Kelvin; 2931 = the fixed 20.0 C placeholder used today)"
ioreg -rn AppleSmartBattery -w0 | grep -E '"(Temperature|ManufactureDate)"'
T=$(ioreg -rn AppleSmartBattery -w0 | awk -F'= ' '/"Temperature"/{print $2; exit}'); [ -n "$T" ] && echo "   = $(( (T-2731)/10 )) C"
echo "== SMC battery temperature keys (expect TB0T/TB1T/TB2T)"; ~/hackintosh/tools/smc/smckeys TB 2>/dev/null
echo "== ACPI errors this boot (baseline 12 lines on 12-15; must not grow)"
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "ACPI Error" OR eventMessage CONTAINS "ACPI Exception"' 2>/dev/null | grep -c ACPI
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "CBSS" OR eventMessage CONTAINS "CBIS" OR eventMessage CONTAINS "HPBATS"' 2>/dev/null | grep -v "log run" | head
