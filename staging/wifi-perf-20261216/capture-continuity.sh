#!/bin/zsh
# Sidecar / Universal Control / AirDrop attempt capture (no sudo). Run, then within 90 s try the feature
# (e.g. Control Center > Display > the iPad; or move the pointer to the iPad's edge; or AirDrop a file).
#   zsh capture-continuity.sh <label> [seconds, default 90]
# Writes logs/cont-<label>-<time>/: driver state before/after (AWDL windows parked or open, demand counters),
# awdl0 packet counters, and the rapportd / SidecarRelay / UniversalControl / sharingd / mDNSResponder (awdl0, D2D)
# lines of the window. Redacted: MACs hashed, device and network names replaced.
set -u
L=${1:-try}; T=${2:-90}; D=${0:A:h}/logs/cont-$L-$(date +%Y%m%d-%H%M%S); mkdir -p $D
red() { python3 -I -c '
import re,sys,hashlib
h=lambda m:"MAC-"+hashlib.sha1(m.group(0).lower().encode()).hexdigest()[:4]
for l in sys.stdin:
    l=re.sub(r"(?i)\b([0-9a-f]{1,2}:){5}[0-9a-f]{1,2}\b",h,l)
    l=re.sub(r"(?i)\b([0-9a-f]{2}-){5}[0-9a-f]{2}\b",h,l)
    l=re.sub(r"(?i)((?:device|network|computer|peer|host)?name|ssid|model|nm|dn)( ?[=:] ?)(\x27[^\x27]*\x27|\"[^\"]*\"|<[^>]*>|[^ ,;)]+)",r"\1\2<name>",l)
    l=re.sub(r"\"[^\"]*(iPad|iPhone|MacBook|iMac|Mac mini|Mac Studio)[^\"]*\"","\"<device>\"",l)
    l=re.sub(r"\x27[^\x27]*(iPad|iPhone|MacBook|iMac|Mac mini|Mac Studio)[^\x27]*\x27","\x27<device>\x27",l)
    l=re.sub(r"[A-Za-z0-9._-]+\.local\.?","<host>.local",l)
    sys.stdout.write(l)'; }
snap() {
  { date '+%H:%M:%S'; ifconfig awdl0 | grep -E 'flags|status'; netstat -I awdl0 | tail -1 | awk '{print "awdl0 ipkts",$5,"opkts",$7}'
    ioreg -l -w0 -c AirportItlwm | grep -E '"(ITLAudit|ITLAWDLFixDfs2|ITLInfraAirtime)"' | cut -c1-1500
    ioreg -l -w0 -c AirportItlwm | grep -o '"ITLInfraCtl" = "[^"]*' | grep -oE 'session2: [^;]*;|activity: [^;]*;'
  } | red > $D/$1.txt; }
START=$(date '+%Y-%m-%d %H:%M:%S'); snap before
echo "capturing $T s into $D - try Sidecar / Universal Control / AirDrop now"
for i in $(seq 1 $((T/10))); do sleep 10; snap during-$i; done
END=$(date '+%Y-%m-%d %H:%M:%S'); snap after
/usr/bin/log show --start "$START" --end "$END" --style compact --predicate '(process IN {"rapportd","SidecarRelay","SidecarDisplayAgent","UniversalControl","sharingd","mDNSResponder","AirPlayXPCHelper"} AND (eventMessage CONTAINS[c] "awdl" OR eventMessage CONTAINS "D2D" OR eventMessage CONTAINS[c] "error" OR eventMessage CONTAINS[c] "fail" OR eventMessage CONTAINS[c] "timeout" OR eventMessage CONTAINS[c] "connect" OR eventMessage CONTAINS[c] "sidecar" OR eventMessage CONTAINS[c] "universal")) OR (process == "kernel" AND eventMessage CONTAINS "wifi-perf")' 2>/dev/null | red | cut -c1-400 > $D/log.txt
{ echo "window $START .. $END"
  echo "awdl0 opkts before/after: $(grep -o 'opkts [0-9]*' $D/before.txt) / $(grep -o 'opkts [0-9]*' $D/after.txt)"
  echo "windows state over time:"; for f in $D/before.txt $D/during-*.txt(N) $D/after.txt; do echo "  $(head -1 $f) $(grep -o '"ITLAWDLFixDfs2" = "[^;]*' $f | cut -d'"' -f4)"; done
  echo "demandwin: $(grep -o 'demandwin [^"]*' $D/after.txt)"
  echo "log lines: $(wc -l < $D/log.txt); awdl0 mentions: $(grep -ci awdl0 $D/log.txt); errors: $(grep -ciE 'error|fail|timeout' $D/log.txt)"
  echo "top errors:"; grep -iE 'error|fail|timeout' $D/log.txt | sed -E 's/^[0-9-]+ [0-9:.]+ +[A-Za-z]+ +//; s/\[[0-9:a-f]+\]//; s/[0-9]+/N/g' | cut -c1-160 | sort | uniq -c | sort -rn | head -12
} > $D/summary.txt
cat $D/summary.txt; echo "send the folder $D"
