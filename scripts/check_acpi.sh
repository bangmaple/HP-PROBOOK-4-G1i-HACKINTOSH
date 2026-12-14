#!/usr/bin/env bash
# Load HP firmware ACPI + EFI SSDTs into acpiexec as Darwin; print _STA of injected objects.
# Note: HP _UPC SSDTs report XHCI.RHUB.HSxx AE_NOT_FOUND here only because acpiexec
# zero-fills NVS (PU2C=0); on hardware PU2C=10 and the ports exist.
# Usage: bash scripts/check_acpi.sh   (Git Bash, from anywhere)
set -e
root="$(cd "$(dirname "$0")/.." && pwd)"
work="$root/acpi-dump/load"
mkdir -p "$work" && rm -f "$work"/*.aml
cp "$root"/acpi-dump/dsl/dsdt.aml "$root"/acpi-dump/dsl/ssdt*.aml "$root"/EFI/OC/ACPI/SSDT-*.aml "$work"/
cd "$work"
C='osi install Darwin;eval \_SB.PC00.LPCB.EC._STA;eval \_SB.PC00.GFX0.PNLF._STA;eval \_SB.ALS0._STA;eval \_SB.USBX._STA;eval \_SB.PC00.MCHC._STA;eval \_SB.PC00.SBUS.BUS0._STA;eval \_SB.C000._STA;eval \XOSI "Windows 2017";eval \_INI;eval \STAS;eval \_SB.PC00.AWAC._STA;eval \_SB.PC00.LPCB.RTC._STA'
"$root/tools/acpiexec.exe" -di -b "$C" dsdt.aml ssdt*.aml SSDT-*.aml 2>&1 \
  | grep -E '^Evaluating|Integer\]|AE_ALREADY_EXISTS' | sed 's/returned object.*//' | paste - - | sed 's/Evaluating //'
