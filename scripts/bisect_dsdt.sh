#!/usr/bin/env bash
# Try patch variants: EXCLUDE regex per run; print error summary.
H=/mnt/c/Users/Administrator/hackintosh
for ex in "$@"; do
  EXCLUDE="$ex" python3 -I $H/scripts/patch_dsdt.py $H/dsdt-fix/dsdt.aml $H/dsdt-fix/mlc.tsv /tmp/D.aml | tail -1
  DSDTSRC=/tmp/D.aml N=4 bash $H/scripts/check_acpi2016.sh | head -5
  echo "=== ^ EXCLUDE='$ex'"
done
