#!/bin/zsh
# Read-only: EC OBF timeout rate this boot + whether SMCSuperIO fan reading is active.
B=$(sysctl -n kern.boottime | sed -E 's/.*sec = ([0-9]+).*/\1/'); NOW=$(date +%s); H=$(( (NOW-B) ))
N=$(/usr/bin/log show --last boot --style compact --predicate 'sender == "AppleACPIEC" AND eventMessage CONTAINS "poll timed out"' 2>/dev/null | grep -c "timed out")
echo "uptime ${H}s, EC OBF timeouts this boot: $N  (baseline 2026-12-14/15: 19 in ~30 h of uptime, ~0.6/h)"
echo "SMCSuperIO: $(ioreg -rd1 -c SMCSuperIO -w0 2>/dev/null | grep -E '"(ChipName|Sensors)"' | tr -s ' ' | tr '\n' ' ')"
echo "fan key: $(~/hackintosh/tools/smc/smckeys F0Ac 2>/dev/null)"
echo "Run for >= 8 h of uptime with normal use before concluding (timeouts are ~1 per 1-2 h)."
