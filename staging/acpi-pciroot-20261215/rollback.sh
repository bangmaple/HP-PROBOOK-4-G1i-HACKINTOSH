#!/usr/bin/env bash
# Restore DSDT.aml (E1+E2) from an install.sh backup dir, only where E3 is still installed.
set -eu
B=${1:?backup dir}; E=${EFI_ROOT:-/Volumes/OCBOOT/EFI}
OUT=a83b70e4c1f23156e2bd5082b96caac8799e6760ed2453a0149196b3683ad63a
for p in OC OCXE; do
  [ -f "$B/$p/DSDT.aml" ] || continue
  f=$E/$p/ACPI/DSDT.aml
  if [ "$(shasum -a 256 "$f" | cut -d' ' -f1)" != $OUT ]; then echo "$p: DSDT.aml is not the E3 file, left alone"; continue; fi
  cp "$B/$p/DSDT.aml" "$f"; sync; echo "$p: restored $(shasum -a 256 "$f" | cut -c1-16)"
done
