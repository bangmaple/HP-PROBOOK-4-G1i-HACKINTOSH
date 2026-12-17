#!/usr/bin/env bash
# acpi-split-20261216: reproduce the whole offline verification (read-only on EFI/OCBOOT copies;
# full configs are only handled in a private temp dir that is deleted at the end).
#   bash tests/verify_offline.sh            -> results/verification.log
set -euo pipefail
W=$HOME/hackintosh/src/acpi-split
H=$HOME/hackintosh
cd "$W"
OUT=$W/results
mkdir -p "$OUT"
LOG=$OUT/verification.log
TMP=$(mktemp -d "${TMPDIR:-/tmp}/acpisplit-verify.XXXX")
trap 'rm -rf "$TMP"' EXIT
IASL_2016=$H/src/battery-info/acpica-2016/generate/unix/bin/iasl
IASL_NEW=$H/downloads/acpica-modern-20261216/src/generate/unix/bin/iasl
IASL_2020=$HOME/src/maciasl-dl/bin/iasl
OCV=$H/tools/oc/x/Utilities/ocvalidate/ocvalidate
exec > >(tee "$LOG") 2>&1
echo "acpi-split-20261216 offline verification - $(date '+%F %T')"
echo "inputs: firmware DSDT $(shasum -a 256 fw/dsdt.aml | cut -c1-16), proven DSDT.aml $(shasum -a 256 live-OC/DSDT.aml | cut -c1-16)"
echo "tools : iasl $($IASL_2016 -v | grep -o 'version [0-9]*') / $($IASL_NEW -v | grep -o 'version [0-9]*') / $($IASL_2020 -v | grep -o 'version [0-9]*'); acpiexec 20160930 (+emulation) / 20260930; ocvalidate (OpenCore 1.0.8 Utilities)"

echo; echo "== 1. patch generation (uniqueness, overlap, OC emulation, relation to proven DSDT.aml)"
python3 -I tools/make_split.py fw/dsdt.aml live-OC/DSDT.aml out | sed 's/^/   /'

echo; echo "== 2. SSDT compile (0 errors / 0 warnings required); shipped AML = iasl 20160930"
for f in SSDT-RTCFIX SSDT-CNVWSTA SSDT-GPEMLC; do
  for I in "$IASL_2016" "$IASL_NEW" "$IASL_2020"; do
    v=$($I -v | grep -o '[0-9]\{8\}')
    r=$($I -p "$TMP/$f-$v" ssdt/$f.dsl 2>&1 | grep -E 'Compilation (complete|successful)|Error|Warning' | tail -1)
    echo "   $f iasl $v: $r"
  done
  cmp -s "$TMP/$f-20160930.aml" ssdt/$f.aml && echo "   $f.aml == iasl 20160930 output ($(shasum -a 256 ssdt/$f.aml | cut -c1-16))" || { echo "   MISMATCH $f.aml"; exit 1; }
done

echo; echo "== 3. acpiexec matrix (mac = ACPICA 20160930 grouped MLC + Darwin + AppleACPIEC 8-bit + Apple PCI handler; win = ACPICA 20260930 inline MLC, no Darwin)"
python3 -I tests/run_matrix.py "$OUT" cur:mac new:mac pristine:mac new-noren:mac simbios:mac \
    pristine:win cur:win new:win new-noren:win pristine+ssdts:win simbios:win | sed 's/^/   /'
python3 -I - "$OUT" <<'EOF'
import json, sys
for r in json.load(open(sys.argv[1] + '/summary.json')):
    if r['tag'] == 'pristine.mac':
        print(f"   {r['tag']}: {len(r['unique_msgs'])} unique messages (firmware DSDT alone is rejected by ACPICA 2016: '{r['unique_msgs'][0][:70]}')")
        continue
    for m in r['unique_msgs']:
        print(f"   {r['tag']}: {m[:150]}")
EOF

echo; echo "== 4. namespace + method results"
for pair in pristine.win:new.win cur.mac:new.mac pristine.win:cur.win pristine.win:pristine+ssdts.win pristine.win:new-noren.win; do
  a=${pair%%:*}; b=${pair#*:}
  python3 -I tests/compare_ns.py "$OUT/$a.log" "$OUT/$b.log" --evals > "$OUT/cmp-$a-vs-$b.txt"
  echo "   -- $a vs $b: $(head -1 "$OUT/cmp-$a-vs-$b.txt")"
  { grep -E 'only in A' "$OUT/cmp-$a-vs-$b.txt" || true; } | sed 's/.*only in A: //; s/ \[.*//' | awk -F. '{print $1"."$2"."$3"."$4}' | sed 's/\.*$//' | sort | uniq -c | sed 's/^/        removed: /'
  { grep -E 'type:|value:' "$OUT/cmp-$a-vs-$b.txt" || true; } | sed 's/^/      /'
  { grep 'eval DIFF' "$OUT/cmp-$a-vs-$b.txt" || true; } | sed 's/  eval DIFF/        eval differs:/'
done
echo "   -- key results (mac = new set on macOS model, win = new set on Windows model, fw = pristine firmware on Windows model):"
python3 -I - "$OUT" <<'EOF'
import re, sys
sys.path.insert(0, 'tests'); import run_matrix as R
labels = list(R.EVALS)
def ev(f):
    L = open(f, encoding='latin-1').read()
    parts = L.split('\nEvaluating ')[1:]
    out = []
    for blk in parts:
        v = re.search(r'\[Integer\] = ([0-9A-F]+)|\[Buffer\] Length \w+ =\s+0000: ((?:[0-9A-F]{2} )+)|failed with status (\S+)|(No object was returned)', blk)
        out.append(next((g for g in v.groups() if g), '?').strip() if v else '?')
    return out
d = sys.argv[1]
mac, win, fw = ev(d + '/new.mac.log'), ev(d + '/new.win.log'), ev(d + '/pristine.win.log')
for i, k in enumerate(labels):
    if any(s in k for s in ('RTC._CRS', 'WRST._STA', 'AWAC._STA', 'OSYS', 'TPD0', 'ECRG', 'XOSI', 'HS10', '_LC7', '_LA7', 'LPCB.EC._STA', 'USBX', 'BAT0._STA')):
        print(f"      {k:36s} mac={mac[i][:40]:40s} win={win[i][:40]:40s} fw={fw[i][:40]}")
EOF

echo; echo "== 5. E1 functional check (LB1/LB2 from seeded BFC: macOS XTLB 8-bit path vs firmware ITLB)"
mkdir -p "$OUT/e1"
python3 -I tests/run_e1.py "$OUT/e1" | sed 's/^/   /'

echo; echo "== 6. config.plist: apply delta to private temp copies of the live configs, ocvalidate, end-to-end patch emulation"
for p in OC OCXE; do
  cp live-$p/config.plist "$TMP/$p-live.plist"
  echo "   $p live state: $(python3 -I tools/apply_acpi_split.py state "$TMP/$p-live.plist" | head -1)"
  python3 -I tools/apply_acpi_split.py apply "$TMP/$p-live.plist" "$TMP/$p-split.plist" out/acpi-patch-DSDT.plist | sed 's/^/   /'
  echo "   $p ocvalidate live : $($OCV "$TMP/$p-live.plist" 2>&1 | tail -1)"
  echo "   $p ocvalidate split: $($OCV "$TMP/$p-split.plist" 2>&1 | tail -1)"
  python3 -I tools/apply_acpi_split.py acpi "$TMP/$p-split.plist" "$OUT/acpi-section-$p.plist"
done
python3 -I - "$TMP" <<'EOF'
import plistlib, sys
sys.path.insert(0, 'tools'); import ocpatch
T = sys.argv[1]
for p in ('OC', 'OCXE'):
    a = plistlib.load(open(f'{T}/{p}-live.plist', 'rb')); b = plistlib.load(open(f'{T}/{p}-split.plist', 'rb'))
    other = [k for k in set(a) | set(b) if k != 'ACPI' and a.get(k) != b.get(k)]
    t = {'DSDT': bytearray(open('fw/dsdt.aml', 'rb').read())}
    for n in [f'ssdt{i}' for i in range(1, 29)] + ['ssdt']:
        t[n] = bytearray(open(f'fw/{n}.aml', 'rb').read())
    hits = {}
    for e in b['ACPI']['Patch']:
        if e['Enabled']:
            for k, v in ocpatch.apply_patch(t, dict(Comment=e['Comment'], Find=e['Find'], Replace=e['Replace'], TableSignature=e['TableSignature'], OemTableId=e['OemTableId'], TableLength=e['TableLength'], Count=e['Count'], Skip=e['Skip'])).items():
                hits[k] = hits.get(k, 0) + v
    ok = bytes(t['DSDT']) == open('out/DSDT-ocpatched.aml', 'rb').read()
    c2 = bytes(t['ssdt10']) == open('../../usb/acpi-opt-20261215/C2-rtd3-errfix/ssdt10-patched.aml', 'rb').read()
    print(f"   {p}: non-ACPI changes {other or 'none'}; replacements {dict((k, v) for k, v in hits.items() if v)}; DSDT == tested {ok}; ssdt10 == C2 {c2}; final DSDT checksum {t['DSDT'][9]:02X}")
x = plistlib.load(open(f'{T}/OC-split.plist', 'rb'))['ACPI']; y = plistlib.load(open(f'{T}/OCXE-split.plist', 'rb'))['ACPI']
print('   OC and OCXE ACPI sections identical after apply:', x == y)
EOF

echo; echo "== 7. OpenCore Base lookups on this DSDT (why Base is not used): ACPIe = OpenCore's AML path parser"
for pth in '\_SB.PC00.LPCB.EC0_.ECRI' '\_SB.PC00.LPCB.RTC_' '\_SB.PC00.CNVW' '\_GPE' '\_SB.PC00.XHCI.RHUB'; do
  echo "   $pth -> $($H/tools/oc/x/Utilities/ACPIe/ACPIe -f fw/dsdt.aml "$pth" 2>&1 | tail -1)"
done
echo; echo "verification finished $(date '+%T')"
