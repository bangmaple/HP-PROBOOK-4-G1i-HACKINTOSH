#!/bin/zsh
# Read-only GPU/power sampler for the battery GPU-clock problem (no sudo, writes nothing).
# Reads ONLY named sysctls: debug.xegfx_gt, debug.hphwp.status, debug.hphwp.edp (1.1.8). Never debug.arlhwp, never sysctl -a.
# usage: measure-gpu-dc.sh [samples=16] [interval_s=0.5] [--bench secs]   (--bench runs tools/hp/gpubench in parallel)
n=${1:-16}; dt=${2:-0.5}; bench=0
[ "$3" = "--bench" ] && bench=${4:-10}
GB=~/hackintosh/tools/hp/gpubench
hasedp=0; sysctl -n debug.hphwp.version 2>/dev/null | grep -q '^11[89]' && hasedp=1
echo "# $(date '+%F %T') hphwp=$(sysctl -n debug.hphwp.version 2>/dev/null) $(pmset -g batt | sed -n 1p)"
sysctl -n debug.hphwp.status | grep -E '^(PSYS|LIMIT_NOW|MMIO_RAPL|DC_PL4)'
[ $hasedp = 1 ] && sysctl -n debug.hphwp.edp >/dev/null 2>&1   # prime the energy counters
if [ "$bench" -gt 0 ]; then (sleep 1; "$GB" "$bench" 2>/dev/null | tail -1 | sed 's/^/BENCH: /') & fi
for i in $(seq $n); do
  gt=$(sysctl -n debug.xegfx_gt | awk '{print "act",$4,"req",$6,"min",$8}')
  st=$(sysctl -n debug.hphwp.status)
  lr=$(echo "$st" | grep -o 'LIMIT_REASONS(64F)=0x[0-9a-f]*' | cut -d= -f2)
  vr=$(echo "$st" | grep -o 'VR_CUR(601)=0x[0-9a-f]*' | cut -d= -f2)
  b=$(ioreg -rn AppleSmartBattery | awk -F' = ' '/"Voltage" =/{v=$2} /"InstantAmperage" =/{a=$2} /"ExternalConnected"/{e=$2} END{if(a>9e18)a=a-18446744073709551616; printf "batt %dmV %dmA %.1fW ext=%s", v, a, v*a/1e6, e}')
  extra=""
  if [ $hasedp = 1 ]; then
    e=$(sysctl -n debug.hphwp.edp)
    extra=" | $(echo "$e" | grep -o 'POWER([^)]*):.*' ) | $(echo "$e" | grep -o 'GT0_PERF_LIMIT_REASONS[^ ]*\]' | sed 's/GT0_PERF_LIMIT_REASONS(1381A8)=/GT0 /')"
  fi
  echo "$(date +%T) $gt 64F=$lr 601=$vr $b$extra"
  sleep $dt
done
wait
