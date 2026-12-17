#!/usr/bin/env bash
# Re-check everything offline on temp copies (no EFI writes):
#  SHA256SUMS, iasl 20160930 recompile of both SSDTs (byte-identical), DSDT edits
#  reproduce the staged DSDT-*.aml, config edit + ocvalidate for OC/OCXE, acpiexec sets.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
EFI=${EFI:-/Volumes/OCBOOT/EFI}
IASL=${IASL:-$HOME/hackintosh/src/hp-fnkeys/acpica-2016/generate/unix/bin/iasl}
OCV=${OCV:-$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate}
T=$(mktemp -d "${TMPDIR:-/tmp}/acpierrfix-val.XXXXXX"); trap 'rm -rf "$T"' EXIT
rc=0
(cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) && echo "SHA256SUMS ok" || { echo "SHA256SUMS FAIL"; rc=1; }
for s in E1-ec-reg/SSDT-ECREG E2-gpe-mlc/SSDT-GPEMLC; do
  cp "$HERE/$s.dsl" "$T/"; b=$(basename $s)
  (cd "$T" && "$IASL" -ve "$b.dsl" >/dev/null 2>&1) && cmp -s "$T/$b.aml" "$HERE/$s.aml" && echo "$b: recompiles identically" || { echo "$b: recompile differs"; rc=1; }
done
for f in E1 E2 E1E2; do
  a=(); [[ $f == *E1* ]] && a+=(--fix E1); [[ $f == *E2* ]] && a+=(--fix E2)
  python3 -I "$HERE/tools/dsdt_errfix.py" "$HERE/dsdt/DSDT-orig.aml" "$T/d.aml" "${a[@]}" >/dev/null && cmp -s "$T/d.aml" "$HERE/dsdt/DSDT-$f.aml" && echo "DSDT-$f.aml reproduced" || { echo "DSDT-$f.aml differs"; rc=1; }
done
for P in OC OCXE; do
  cmp -s "$EFI/$P/ACPI/DSDT.aml" "$HERE/dsdt/DSDT-orig.aml" && echo "EFI/$P DSDT.aml = DSDT-orig.aml" || echo "EFI/$P DSDT.aml differs from DSDT-orig.aml (already patched or rebuilt)"
  cp "$EFI/$P/config.plist" "$T/$P.plist"
  python3 -I "$HERE/tools/apply_config.py" "$T/$P.plist" --add E1 --add E2 >/dev/null
  "$OCV" "$T/$P.plist" 2>&1 | grep -q 'No issues found' && echo "$P config + E1 + E2: ocvalidate no issues" || { echo "$P: ocvalidate FAIL"; rc=1; }
done
for s in base e1 e2 new; do bash "$HERE/tests/run_acpiexec.sh" $s | grep -E '^== set|totals'; done
exit $rc
