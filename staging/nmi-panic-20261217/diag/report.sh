#!/bin/zsh
# report.sh [minutes=0]  (user, no sudo). IPIProbe results for this boot: properties, LATE/pending log lines with kernel
# symbols (unslid addresses resolved against /System/Library/Kernels/kernel, kext addresses against kmutil showloaded).
# minutes > 0: also samples the "Package" (PC2..PC10 residency) and per-CPU deep-idle shares every 10 s, for the
# power comparison cstates=330 vs none (run idle, same brightness, on battery). Never runs spindump.
set -u
M=${1:-0}; S=$(sysctl -n kern.boottime | sed -E 's/.*sec = ([0-9]+).*/\1/')
ioreg -rc IPIProbeSvc -w0 -d1 | grep -E '"(Status|XCPM C-states|Package|PerCPU|Late)"' | sed 's/","/"\n  "/g' | cut -c1-400
echo "--- log (this boot)"
/usr/bin/log show --start "$(date -r $S '+%Y-%m-%d %H:%M:%S')" --style compact --predicate 'process == "kernel" AND eventMessage CONTAINS "IPIProbe"' 2>/dev/null \
  | grep -v '^Timestamp' > /tmp/ipiprobe.$$ || true
REF=$(ioreg -rc IPIProbeSvc -w0 -d1 | grep -o 'kernel ref 0x[0-9a-f]*' | cut -c12-)
python3 -I - /tmp/ipiprobe.$$ "${REF:-0}" <<'PY'
import sys, re, subprocess, bisect
lines = open(sys.argv[1]).read().splitlines()
nm = subprocess.run(["nm", "-n", "/System/Library/Kernels/kernel"], capture_output=True, text=True).stdout.split("\n")
ks = [(int(l.split()[0], 16), l.split()[2]) for l in nm if len(l.split()) == 3 and l.split()[1] in "tT"]
ka = [a for a, _ in ks]
ref = int(sys.argv[2], 16); slide = (ref - dict((n, a) for a, n in ks).get("_mp_cpus_call", ref)) if ref else 0
kl = subprocess.run(["kmutil", "showloaded", "--list-only"], capture_output=True, text=True).stdout.split("\n")
kx = []
for l in kl:
    t = l.split()
    if len(t) > 6 and t[2].startswith("0x"):
        kx.append((int(t[2], 16), int(t[3], 16), t[5]))
def sym(a):
    for b, sz, n in kx:
        if b <= a < b + sz: return "%s+%#x" % (n, a - b)
    return ksym(a - slide) if slide else None
def ksym(u):
    i = bisect.bisect_right(ka, u) - 1
    return "%s+%#x" % (ks[i][1], u - ks[i][0]) if i >= 0 and u - ks[i][0] < 0x10000 else None
for l in lines:
    out = l[:200]
    m = re.search(r"unslid (0x[0-9a-f]+)", l)
    if m and int(m.group(1), 16): out += "\n    rip " + (ksym(int(m.group(1), 16)) or "?")
    for f in re.findall(r"fr ((?:0x[0-9a-f]+ ?)+)", l)[:1]:
        out += "\n    frames " + " < ".join(sym(int(x, 16)) or "%s" % x for x in f.split() if int(x, 16))
    print(out)
PY
rm -f /tmp/ipiprobe.$$
[ "$M" -gt 0 ] 2>/dev/null || exit 0
echo "--- sampling $M min (idle the machine)"
for i in $(seq 1 $((M * 6))); do
  sleep 10
  echo "$(date +%T) $(ioreg -rc IPIProbeSvc -w0 -d1 | grep -o '"Package" = "[^"]*' | cut -c14-)"
done
