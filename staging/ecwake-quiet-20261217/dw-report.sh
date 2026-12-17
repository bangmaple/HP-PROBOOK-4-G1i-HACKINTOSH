#!/bin/zsh
# After a battery lid-closed sleep with ECWK dark wakes (run within ~1 h of waking; the kernel log keeps ~1 h):
#   zsh dw-report.sh [minutes, default 60]  -> prints and saves dw-report-<time>.txt here
HERE=$(cd "$(dirname "$0")" && pwd); M=${1:-60}; O=$HERE/dw-report-$(date +%Y%m%d-%H%M%S).txt
{
echo "== dark wakes (pmset)"; pmset -g log | grep -E " (DarkWake|Wake) from " | tail -12 | cut -c1-160
echo "== powerd enumeration assertion"; /usr/bin/log show --last ${M}m --predicate 'process == "powerd" AND eventMessage CONTAINS "Wait for Device enumeration"' 2>/dev/null | grep -o -E "^[0-9-]+ [0-9:.]+|(Created|Released|TimedOut)|age:[0-9:]+" | paste - - -
echo "== HPECWake busy snapshots (kernel log)"; /usr/bin/log show --last ${M}m --predicate 'process == "kernel" AND eventMessage CONTAINS "HPECWake"' 2>/dev/null | cut -c1-26,85-400 | tail -40
echo "== status"; sysctl -n debug.hpecwake.status | tr '|' '\n'
echo "== ioreg LastDarkWakeBusy"; ioreg -rc HPECWake -w0 -d1 | grep -A6 LastDarkWakeBusy
echo "== busy now (awake)"; sysctl -n debug.hpecwake.busy
} 2>&1 | tee "$O"; echo "saved $O"
