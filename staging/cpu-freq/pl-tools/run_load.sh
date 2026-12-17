#!/bin/zsh
D=${OUT:-/tmp}; T=$(cd "$(dirname "$0")" && pwd)
CF=/Users/bangmaple/hackintosh/usb/cpu-freq/cpufreq
$T/iorloop 1000 85 > $D/load_ior.txt &
IP=$!
( for i in {1..17}; do echo "== $(date +%T)"; sysctl -n debug.hphwp.status | grep -E 'MSR_610|LIMIT_REASONS|MMIO_RAPL|EXTRA'; sleep 5; done ) > $D/load_hwp.txt &
HP=$!
sleep 3
$CF -t 16 -d 75000 > $D/load_cf.txt 2>&1
wait $IP $HP
