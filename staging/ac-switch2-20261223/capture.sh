#!/bin/zsh
# capture.sh [ac|none]: NO sudo, read-only.
#   ac   (default) 40 s: beeps to unplug at 10 s and to plug back in at 23 s.
#   none 15 s without touching the charger (control run).
set -u
HERE=${0:A:h}; MODE=${1:-ac}
case $MODE in ac) DUR=40 ;; none) DUR=15 ;; *) echo "usage: capture.sh [ac|none]"; exit 2 ;; esac
OUT="$HERE/capture-$MODE-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT" || exit 1
T0=$(date '+%Y-%m-%d %H:%M:%S')
RAW=$(/usr/sbin/sysctl -n debug.hphwp.edp | grep -aoE ' 1B1=0x[0-9a-f]+' | cut -d= -f2)
[[ -n $RAW ]] && TEMP=$(( 105 - ((RAW >> 16) & 0x7F) )) && echo "CPU package: ${TEMP} C" && (( TEMP >= 85 )) && echo "Too hot for a clean test: close heavy apps, wait, and start again." && { rmdir "$OUT"; exit 3 }
echo "Recording ${DUR}s. Keep a video playing the whole time."
if [[ $MODE == ac ]]; then
  ( sleep 10; print "\a>>> UNPLUG the charger now"; sleep 13; print "\a>>> PLUG it back in now" ) & P=$!
fi
"$HERE/acsample2" "$OUT" $DUR; RC=$?
[[ -n ${P:-} ]] && wait $P
(( RC == 0 )) || { echo "sampler failed (exit $RC)"; exit $RC }
sleep 1
/usr/bin/log show --start "$T0" --end "$(date '+%Y-%m-%d %H:%M:%S')" --style compact --predicate 'process == "kernel" AND (eventMessage CONTAINS "PMRD: clamshell" OR eventMessage CONTAINS "notification received in message" OR eventMessage CONTAINS "IOAccelDisplayPipeTransaction" OR eventMessage CONTAINS "composite finished")' 2>/dev/null | awk '!seen[$0]++' > "$OUT/log.txt"
tail -8 /Library/Logs/CoreMonitor/helper.log > "$OUT/helper.txt" 2>/dev/null
/usr/bin/python3 -I "$HERE/analyze.py" "$OUT" | tee "$OUT/result.txt"
print "\a\nDone. Saved in $OUT"
