#!/bin/bash
# ebsec.sh SECS OUT: per second: execbuf count, avg ioctl us, avg v:pin us, new-handle lut misses, max bufs/exec unchanged
N=$1; OUT=$2; p=""
for i in $(seq $N); do
  l=$(sysctl -n debug.xegfx_eb | awk '$1=="ioctl"{a=$3;b=$5} $1=="v:pin"{c=$5} $1=="lut_miss"{d=$3} END{print a,b,c,d}')
  if [ -n "$p" ]; then set -- $p $l; n=$(( $5-$1 )); [ $n -gt 0 ] && echo "$(date +%T) exec $n ioctl_avg $(( ($6-$2)/n )) pin_avg $(( ($7-$3)/n )) newh $(( $8-$4 )) pin_ms $(( ($7-$3)/1000 ))" || echo "$(date +%T) exec 0"; fi
  p=$l; sleep 1
done > $OUT
