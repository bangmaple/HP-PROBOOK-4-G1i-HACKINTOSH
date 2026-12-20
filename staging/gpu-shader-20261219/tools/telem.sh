#!/bin/bash
# telem.sh SECONDS OUT : GT act/req + rc6 delta per 250 ms (read-only sysctls)
N=$(( $1 * 4 )); OUT=$2; prev=""
for i in $(seq $N); do
  t=$(date +%H:%M:%S.%N 2>/dev/null | cut -c1-12); [ ${#t} -lt 9 ] && t=$(perl -MTime::HiRes=time -e 'printf "%.2f",time')
  gt=$(sysctl -n debug.xegfx_gt | awk '{print $4, $6}')
  rc=$(sysctl -n debug.xegfxaccel_gpu_sensors_status | sed -n 's/.*rc6 0x\([0-9a-f]*\).*/\1/p')
  rcd=$(( 16#$rc )); pct=""
  [ -n "$prev" ] && pct=$(( (rcd - prev) * 128 / 250000 ))   # 1.28us units over 250ms -> %
  prev=$rcd
  echo "$t act/req $gt rc6% $pct"
  sleep 0.25
done > "$OUT"
