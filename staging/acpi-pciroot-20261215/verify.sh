#!/usr/bin/env bash
# After reboot: is the PciConfig exception gone, and do PCI_Config regions under PC00 still work?
echo "DSDT.aml OC: $(shasum -a 256 /Volumes/OCBOOT/EFI/OC/ACPI/DSDT.aml 2>/dev/null | cut -c1-16) (E3 = a83b70e4c1f23156)"
n=$(/usr/bin/log show --last boot --predicate 'process == "kernel" AND eventMessage CONTAINS "PciConfig handler"' --style compact 2>/dev/null | grep -c "PciConfig handler")
echo "PciConfig exception lines this boot: $n (expected 0; before E3: 2 = one message logged twice)"
/usr/bin/log show --last boot --predicate 'process == "kernel" AND (eventMessage BEGINSWITH "ACPI Error" OR eventMessage BEGINSWITH "ACPI Exception" OR eventMessage BEGINSWITH "ACPI Warning")' --style compact 2>/dev/null | tail -n +2 | sed 's/^/  /'
echo "CNVW (Wi-Fi ACPI node) present:"; ioreg -p IOACPIPlane -w0 | grep -E "CNVW@|THC0@" | sed 's/^ */  /'
echo "Wi-Fi interface:"; networksetup -listallhardwareports 2>/dev/null | grep -A1 "Wi-Fi" | grep Device | sed 's/^/  /'
