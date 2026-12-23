#!/bin/bash
# A/B of debug.xegfx_slpc_fw while YOU run the workload (game, video, 4K scrolling). This script creates no load.
#   sudo bash ab-test.sh [seconds per step, default 30]     restores the old value on exit
set -u
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
N=${1:-30}; g() { sysctl -n "$1" 2>/dev/null; }
OLD=$(g debug.xegfx_slpc_fw); [ -n "$OLD" ] || { echo "debug.xegfx_slpc_fw is missing: XeGfx 0.0.63 is not running" >&2; exit 1; }
trap 'sysctl debug.xegfx_slpc_fw="$OLD" >/dev/null; echo "restored debug.xegfx_slpc_fw=$(g debug.xegfx_slpc_fw)"' EXIT
trap 'exit 130' INT TERM
for v in 0 1 1 0 0 1; do
  sysctl debug.xegfx_slpc_fw=$v >/dev/null || { echo "cannot set $v" >&2; exit 1; }
  sleep 3; echo "===== $(g debug.xegfx_slpc_state)"
  for _ in $(seq 1 "$N"); do g debug.xegfx_gt_act; sleep 1; done | awk '$1>0{s+=$1;n++; if(min==""||$1<min)min=$1; if($1>max)max=$1} END{if(n)printf "act MHz: mean %.0f min %d max %d (%d awake samples)\n",s/n,min,max,n; else print "GPU was asleep"}'
  g debug.hphwp.edp | grep -o 'GT0_PERF_LIMIT[^ ]*' | head -1
done
