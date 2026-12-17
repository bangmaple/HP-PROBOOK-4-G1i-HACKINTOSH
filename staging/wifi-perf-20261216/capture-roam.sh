#!/bin/zsh
# Walk test capture (no sudo). Start it next to node A, walk to node B, stay there 60 s, press Ctrl-C.
#   zsh capture-roam.sh [label]
# Every 2 s: channel and transmit rate of en1 (system_profiler; Tahoe hides RSSI there), the roam counters (ITLAudit), and a ping to the gateway.
# At the end: the WCL (IO80211 corecapture) join/roam/link lines and airportd auto-join lines of the window.
# Everything written is redacted: MAC/BSSID -> BSSID-<4 hex hash>, SSID names -> <ssid>.
set -u
L=${1:-walk}; D=${0:A:h}/logs/roam-$L-$(date +%Y%m%d-%H%M%S); mkdir -p $D
START=$(date '+%Y-%m-%d %H:%M:%S')
red() { python3 -I -c '
import re,sys,hashlib
h=lambda m:"BSSID-"+hashlib.sha1(m.group(0).lower().encode()).hexdigest()[:4]
for l in sys.stdin:
    l=re.sub(r"(?i)\b([0-9a-f]{1,2}:){5}[0-9a-f]{1,2}\b",h,l)
    l=re.sub(r"ssid\[ ?\d+\]=\x27[^\x27]*\x27","ssid=<ssid>",l)
    l=re.sub(r"(?i)(ssid[=:] ?)(\x27[^\x27]*\x27|\"[^\"]*\"|[^ ,)]+)",r"\1<ssid>",l)
    l=re.sub(r"(?i)((?:network)?name|ssid_str|known network|candidate) ?(=|:)? ?(\"[^\"]*\"?|\x27[^\x27]*\x27)",r"\1 \2 <ssid>",l)
    sys.stdout.write(l)'; }
GW=$(route -n get default 2>/dev/null | awk '/gateway/{print $2}')
echo "capture to $D (gateway ping: ${GW:-none}); Ctrl-C to stop"
stop() {
  END=$(date '+%Y-%m-%d %H:%M:%S')
  /usr/bin/log show --start "$START" --end "$END" --style compact \
    --predicate 'process == "kernel" AND eventMessage CONTAINS "InterfaceLogs" AND (eventMessage CONTAINS "JOIN_MANAGER" OR eventMessage CONTAINS "leaveNetworkCommand" OR eventMessage CONTAINS "setLinkChangedEventData" OR eventMessage CONTAINS "getJoinCandidatesList" OR eventMessage CONTAINS "isJoinProcessDone" OR eventMessage CONTAINS "unable to set assoc" OR eventMessage CONTAINS "populateJoinStatus@" OR eventMessage CONTAINS "Roam candidate" OR eventMessage CONTAINS "WCL Left BSS" OR eventMessage CONTAINS "ROAM_MANAGER")' \
    2>/dev/null | red > $D/wcl.txt
  /usr/bin/log show --start "$START" --end "$END" --style compact \
    --predicate 'process == "airportd" AND (eventMessage CONTAINS "AUTO-JOIN" OR eventMessage CONTAINS[c] "join") AND NOT eventMessage CONTAINS "is not allowed (error=(1 \x27Known network profile unused"' \
    2>/dev/null | red | cut -c1-400 > $D/airportd.txt
  ioreg -l -w0 -c AirportItlwm | grep -E '"ITL(Audit|InfraDiag|FwRestarts)"' | red > $D/itl-end.txt
  { echo "window $START .. $END"
    echo "link drops (rows with state != RUN/4):"; awk '$3!="4"' $D/samples.txt | head -40
    echo "roam leaves:"; grep -o 'leaves for a stronger node [0-9]* (last[^)]*)' $D/itl-end.txt
    echo "WCL join requests: $(grep -c JOIN_REQ $D/wcl.txt), refused candidates: $(grep -c 'unable to set assoc' $D/wcl.txt), link-down leaves: $(grep -c 'link down indication' $D/wcl.txt)"
  } > $D/summary.txt
  cat $D/summary.txt; echo "send the folder $D"; exit 0
}
trap stop INT TERM
echo "time txrate state(4=RUN) channel ping_ms roam(scans/leaves)" > $D/samples.txt
while true; do
  t=$(date +%H:%M:%S)
  inf=$(ioreg -l -w0 -c AirportItlwm | grep -E '"ITLAudit"' | grep -o 'roam [0-9]: roam scans [0-9]*, leaves for a stronger node [0-9]*' | awk '{print $5"/"$11}')
  ph=$(system_profiler SPAirPortDataType 2>/dev/null | awk '/Current Network Information/{f=1} f&&/Channel:/{c=$2} f&&/Transmit Rate:/{print $3, c; exit}')
  st=$( [ -n "$ph" ] && echo 4 || echo 0 )
  p=$( [ -n "$GW" ] && ping -b en1 -c1 -t1 $GW 2>/dev/null | awk -F'time=' '/time=/{print $2+0}' )
  echo "$t ${ph:-- -} $st ${p:--} ${inf:--}" | awk '{print $1,$2,$4,$3,$5,$6}' >> $D/samples.txt
  sleep 2
done
