#!/bin/bash
# verify.sh — after a boot: which ctra2 mode is live, what XNU's primary/secondary map looks like, and where load lands.
# No root, no debug.arlhwp, no sysctl -a. Takes ~2.5 min (load test) unless --quick.
D=$(cd "$(dirname "$0")/.." && pwd)
echo "boot-args ctr/hc: $(nvram boot-args 2>/dev/null | tr ' \t' '\n\n' | grep -E '^(ctr|hc)' | tr '\n' ' ')"
sysctl kern.sched hw.physicalcpu hw.logicalcpu
ioreg -w0 -r -c CpuTopologyRebuild -l -a > /tmp/ctr-verify.plist
/usr/bin/python3 -I - <<'PY'
import plistlib
e=plistlib.load(open('/tmp/ctr-verify.plist','rb'))
e=e[0] if isinstance(e,list) else e
print('A2Status:', e.get('A2Status'))
d=e.get('A2PsetDump','')
print('\n'.join(l for l in d.splitlines() if 'PSET' in l))
PY
rm -f /tmp/ctr-verify.plist
sysctl -n debug.hphwp.status 2>/dev/null | grep -E '^CPU[0-9]+\[' | awk '{print $1}' | tr '\n' ' '; echo
if sysctl -n debug.hc_stat >/dev/null 2>&1; then
  echo "--- IntelHybridCores"; sysctl -n debug.hc_selftest; sysctl -n debug.hc_stat; sysctl -n debug.hc_log | tail -8
fi
[ "$1" = --quick ] && exit 0
"$D/tools/cpuload" 5 12 | tail -1 | sed 's/^avg/idle-60s/'
bash "$D/tools/loadtest.sh" 10
