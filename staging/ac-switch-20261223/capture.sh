#!/bin/zsh
# capture.sh [seconds, default 50, max 60]: NO sudo, read-only. Records one unplug and one replug.
set -u
HERE=${0:A:h}; DUR=${1:-50}
[[ $DUR == <1-60> ]] || { echo "seconds must be 1..60"; exit 2 }
OUT="$HERE/capture-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$OUT" || exit 1
T0=$(date '+%Y-%m-%d %H:%M:%S')
echo "Recording ${DUR}s. Start on the charger, with a video playing."
if (( DUR >= 40 )); then
  ( sleep 10; print "\a>>> UNPLUG the charger now"; sleep 15; print "\a>>> PLUG it back in now" ) & P=$!
fi
"$HERE/acsample" "$OUT" "$DUR"; RC=$?
[[ -n ${P:-} ]] && wait $P
(( RC == 0 )) || { echo "sampler failed (exit $RC)"; exit $RC }
sleep 1
/usr/bin/log show --start "$T0" --end "$(date '+%Y-%m-%d %H:%M:%S')" --style compact --predicate '(process == "kernel" AND (eventMessage CONTAINS "PMRD: clamshell" OR eventMessage CONTAINS "IOAccelDisplayPipeTransaction" OR eventMessage CONTAINS "composite finished" OR eventMessage CONTAINS "XeGfxDisplay" OR eventMessage CONTAINS "HPECWake" OR eventMessage CONTAINS "arlhwp")) OR (process == "powerd" AND eventMessage CONTAINS "Power Source change")' 2>/dev/null | awk '!seen[$0]++' > "$OUT/log.txt"
tail -8 /Library/Logs/CoreMonitor/helper.log > "$OUT/helper.txt" 2>/dev/null
/usr/bin/python3 -I "$HERE/analyze.py" "$OUT" | tee "$OUT/result.txt"
echo "\nSaved in $OUT"
