#!/usr/bin/env bash
# Reproduce macOS ACPI load (ACPICA 20160930) with HP firmware tables + EFI SSDTs. Run in WSL.
# Usage: bash check_acpi2016.sh [extra.aml ...]   -> log in acpi-dump/acpi2016.log
H=/mnt/c/Users/Administrator/hackintosh
AE=~/acpica/acpica-20160930/generate/unix/bin/acpiexec
W=/tmp/acpiload; rm -rf $W; mkdir -p $W
cp ${DSDTSRC:-$H/acpi-dump/dsl/dsdt.aml} $W/dsdt.aml; [ -f $H/EFI/OC/ACPI/DSDT.aml ] && [ -z "$RAW" ] && cp $H/EFI/OC/ACPI/DSDT.aml $W/dsdt.aml; cp $H/acpi-dump/dsl/ssdt*.aml $W/
cp $H/EFI/OC/ACPI/SSDT-*.aml $W/ 2>/dev/null
for x in "$@"; do cp "$x" $W/; done
cd $W
DS=${DSDT:-dsdt.aml}
C='osi install Darwin;eval \_SB.PC00._INI;eval \OSYS;eval \_SB.PC00.I2C0.TPD0._STA;eval \_SB.PC00.I2C0.TPD0._CRS;eval \_SB.PC00.LPCB.EC._STA;eval \STAS;eval \PCHS;eval \_SB.PC00.XHCI._ADR;eval \_SB.PC00.GFX0._ADR;eval \_SB.PC00.RP09.PXSX._ADR'
timeout 120 $AE -di -b "$C" $DS $(ls ssdt*.aml SSDT-*.aml 2>/dev/null | grep -v "^${DS}$") > $H/acpi-dump/acpi2016.log 2>&1
grep -nE 'ACPI (Error|Exception|Warning)|Firmware Error|AE_[A-Z_]+' $H/acpi-dump/acpi2016.log | grep -v AE_OK | head -${N:-25}
echo "--- totals: $(grep -cE 'ACPI Error|Firmware Error' $H/acpi-dump/acpi2016.log) errors"
grep -A1 -E '^Evaluating' $H/acpi-dump/acpi2016.log | grep -vE '^--' | paste - - | sed 's/returned object.*//' | head
