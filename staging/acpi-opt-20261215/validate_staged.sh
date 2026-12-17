#!/usr/bin/env bash
# Dry run of every staged change on TEMPORARY copies of EFI/OC and EFI/OCXE
# config.plist: apply -> ocvalidate -> diff (ACPI / boot-args / RP09+NVMe props
# only, never PlatformInfo) -> revert -> check the round trip is exact.
# Writes the diffs to ./staged-diffs/. Reads /Volumes/OCBOOT, never writes it.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
EFI=${EFI:-/Volumes/OCBOOT/EFI}
AC="python3 -I $HERE/apply_config.py"
OUT=$HERE/staged-diffs; mkdir -p "$OUT"
T=$(mktemp -d "${TMPDIR:-/tmp}/acpiopt-val.XXXXXX"); chmod 700 "$T"
trap 'rm -rf "$T"' EXIT

ocv() {  # print only the verdict; drop any line that could carry identity data
  "$OCV" "$1" 2>&1 | grep -viE 'serial|mlb|uuid|rom|platforminfo|NOTE: This version' | grep -v '^\s*$' | tail -3
}

rc=0
for P in OC OCXE; do
  cp "$EFI/$P/config.plist" "$T/orig.plist"
  for SET in C1 C2 C3 C4 D0 S1 S2 S3 S4 S5 X1 "C1,C2,C3"; do
    cp "$T/orig.plist" "$T/w.plist"
    $AC --config "$T/w.plist" --changes "$SET" --diff > "$OUT/$P-${SET//,/+}.diff"
    v=$(ocv "$T/w.plist")
    echo "$P $SET: $(echo "$v" | tail -1)"
    echo "$v" | grep -q 'No issues found' || rc=1
    # round trip: revert against the original must give the original back
    $AC --config "$T/w.plist" --changes "$SET" --revert --orig "$T/orig.plist" > /dev/null
    if ! python3 -I -c 'import plistlib,sys; a=plistlib.load(open(sys.argv[1],"rb")); b=plistlib.load(open(sys.argv[2],"rb")); sys.exit(0 if a==b else 1)' "$T/orig.plist" "$T/w.plist"; then
      echo "  !! revert of $SET is not exact"; rc=1
    fi
  done
done
echo "diffs in $OUT"; exit $rc
