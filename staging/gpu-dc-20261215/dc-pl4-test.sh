#!/bin/zsh
# One-shot runtime proof test for the battery GPU clamp (USER runs it with sudo, ON BATTERY, HWPFix 1.1.8 loaded).
# A: baseline gpubench at the firmware's battery PL4 (80 W)
# B: debug.hphwp.dc_pl4=120 (the kext caps it to the battery current budget, ~100 W on a full pack) -> gpubench
# C: debug.hphwp.dc_pl4=-1 -> the firmware value (0x280) is written back; verified.
# Nothing persists: a reboot, an AC replug or `sysctl debug.hphwp.dc_pl4=-1` all end it.
set -u
H=${0:A:h}; M=$H/measure-gpu-dc.sh; OUT=$H/measurements-20261215/dc-pl4-test-$(date +%H%M%S).txt
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ "$(sysctl -n debug.hphwp.version 2>/dev/null)" = 118 ] || { echo "HWPFix 1.1.8 not loaded"; exit 1; }
pmset -g batt | grep -q "Battery Power" || { echo "unplug the charger first (test is for battery)"; exit 1; }
{
echo "== A: firmware battery PL4"; zsh $M 16 0.5 --bench 10
echo "== B: dc_pl4=120"; sysctl -w debug.hphwp.dc_pl4=120; sleep 2; sysctl -n debug.hphwp.edp | grep -E '^(PL4|DC_PL4)'
zsh $M 16 0.5 --bench 10
sysctl -n debug.hphwp.edp | grep -E '^(PL4|GT0|DC_PL4)'
echo "== C: restore"; sysctl -w debug.hphwp.dc_pl4=-1; sleep 1; sysctl -n debug.hphwp.edp | grep -E '^(PL4|DC_PL4)'
} 2>&1 | tee "$OUT"
echo "saved $OUT"
