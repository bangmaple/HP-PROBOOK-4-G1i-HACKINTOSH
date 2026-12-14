#!/usr/bin/env bash
# Regenerate acpi-hp/DSDT.aml from the firmware DSDT (re-run after any BIOS update). Run in WSL.
#  1. dump DSDT on Windows first: tools\acpidump.exe -b -n DSDT  (-> acpi-dump/dsdt.dat)
#  2. bash scripts/make_dsdt.sh
set -e
H=/mnt/c/Users/Administrator/hackintosh
mkdir -p $H/dsdt-fix && cp $H/acpi-dump/dsdt.dat $H/dsdt-fix/dsdt.aml
cd $H/dsdt-fix && $H/tools/iasl.exe -l -d dsdt.aml >/dev/null 2>&1 || true   # mixed ASL/AML listing -> dsdt.dsl
python3 -I $H/scripts/mlc_ifs.py dsdt.dsl > mlc.tsv
python3 -I $H/scripts/mlc_verify.py dsdt.aml mlc.tsv
python3 -I $H/scripts/patch_dsdt.py dsdt.aml mlc.tsv $H/acpi-hp/DSDT.aml | tail -2
[ -x ~/acpica/acpica-20160930/generate/unix/bin/acpiexec ] || bash $H/scripts/build_acpica2016.sh
DSDTSRC=$H/acpi-hp/DSDT.aml bash $H/scripts/check_acpi2016.sh | grep -E 'totals|Error' | head
