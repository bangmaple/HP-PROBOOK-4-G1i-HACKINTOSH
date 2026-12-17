#!/bin/zsh
# battery_test.sh - CPU clock / power check, no sudo, no sysctl writes, no pmset changes.
# Run once on AC and once on battery (unplug, wait 30 s, then run). ~75 s total, one 40 s all-core load.
#   zsh ~/hackintosh/usb/cpu-freq/pl-tools/battery_test.sh
# Output: ~/hackintosh/usb/cpu-freq/pl-tools/measurements-<date>/<time>-<ac|batt>/
T=${0:A:h}; CF=${T:h}/cpufreq
SRC=$(pmset -g batt | head -1 | grep -q 'Battery Power' && echo batt || echo ac)
D=$T/measurements-$(date +%Y%m%d)/$(date +%H%M%S)-$SRC; mkdir -p $D; cd $D
snap() { echo "== $(date +%T) $1"; pmset -g batt | head -2; sysctl machdep.xcpm.power_source machdep.xcpm.lpm_enabled
         sysctl -n debug.hphwp.status | grep -vE '^CPU'
         sysctl -n debug.hphwp.status | grep -E '^CPU' | sed -E 's/cap\([^)]*\) //; s/ age=.*//'; }
snap idle > hwp.txt
echo "--- idle 6 s";  $CF --ior-cores 2000 3 > idle_ior.txt
echo "--- 1 thread 15 s"
$T/iorloop 1000 16 > st_pkg.txt & ( sleep 8; snap 1T >> hwp.txt ) &
$CF -t 1 -d 15000 > st_cf.txt 2>&1; wait
echo "--- 16 threads 40 s"
$T/iorloop 1000 42 > mt_pkg.txt & ( for i in 1 2 3; do sleep 12; snap 16T >> hwp.txt; done ) &
$CF -t 16 -d 40000 > mt_cf.txt 2>&1; wait
echo "source=$SRC  dir=$D"
grep cluster st_cf.txt mt_cf.txt
awk '{print $4}' mt_pkg.txt | tail -20 | tr '\n' ' '; echo " <- package W, last 20 s of 16T"
grep -E '^== |LIMIT_REASONS|LIMIT_NOW|MSR_610' hwp.txt
