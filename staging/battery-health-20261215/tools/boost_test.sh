#!/bin/zsh
# Read-only power-path test (user-run). On AC: runs the existing 75 s CPU load and samples every 0.5 s
# SMC PSTR/PDTR/PPBR/B0AC/B0AV/PCPT/PC0C + AppleSmartBattery amperage + debug.hphwp limit lines.
# Optional: start a GPU load yourself (e.g. a Metal benchmark) before running, to push total power above the adapter.
#   OUT=<dir> zsh boost_test.sh      -> <dir>/smc.txt ior.txt hwp.txt load_*.txt
set -e
H=$(cd "$(dirname "$0")" && pwd); OUT=${OUT:-/tmp/boost-$(date +%H%M%S)}; mkdir -p "$OUT"
clang -O2 -o "$OUT/smcr" "$H/smcr.c" -framework IOKit -framework CoreFoundation 2>/dev/null
( "$OUT/smcr" 190 > "$OUT/smc.txt" ) &
( for i in $(seq 1 180); do printf "%s " "$(date +%s)"; ioreg -rn AppleSmartBattery -w0 | grep -E '^\s+"(InstantAmperage|Amperage|Voltage|IsCharging|ExternalConnected)" =' | tr -d ' "' | tr '\n' ' '; echo; sleep 0.5; done > "$OUT/ior.txt" ) &
( for i in $(seq 1 48); do echo "== $(date +%T)"; sysctl -n debug.hphwp.status | grep -E 'LIMIT_REASONS|PKG_THERM|MSR_610|PSYS'; sleep 2; done > "$OUT/hwp.txt" ) &
sleep 5; OUT="$OUT" zsh ~/hackintosh/usb/cpu-freq/pl-tools/run_load.sh; wait
awk 'NR>1 && $2>m{m=$2} NR>1 && $4>b{b=$4} END{print "peak PSTR",m,"W; peak battery discharge PPBR",b,"W"}' "$OUT/smc.txt"
echo "results in $OUT"
