#!/bin/zsh
# wifiperf5 (itlaudit 0x800 nekorx): AirDrop both ways WITHOUT Ethernet, plus the router link during it. No sudo.
#   zsh capture-nekorx.sh <label> [seconds]     (default 150 s for the AirDrop phase; Ctrl-C ends phase 2 early)
# Phase 1 (idle, ~45 s): ping the router 30 s + networkQuality once. Phase 2: you AirDrop iPhone -> Mac and
# Mac -> iPhone (Finder > AirDrop, iPhone share sheet) while ping runs the whole time and networkQuality runs once.
# Writes hw-test-nekorx-<label>-<ts>/ here (MACs, device names, IPs redacted). Unplug Ethernet first.
set -u
D=${0:A:h}; L=${1:-test}; SECS=${2:-150}; TS=$(date +%Y%m%d-%H%M%S); O=$D/hw-test-nekorx-$L-$TS; mkdir -p $O
red() { perl -pe 's/([0-9a-f]{2}:){5}[0-9a-f]{2}/<mac>/gi; s/bangmaple[ _-]?\w*/<device>/gi; s/name:[^ ,]+( iphone)?/name:<dev>/gi; s/\b(\d{1,3}\.){3}\d{1,3}\b/<ip>/g'; }
KEYS='ITLAWDLPktDiag|ITLAWDLCoexForwarded|ITLAWDLCoexActionOffChannel|ITLAWDLFixDfs2Roc|ITLAWDLWinDiag|ITLAudit|ITLAWDLRxSummary|ITLAWDLFixDfs2|ITLAWDLMldFix|ITLInfraPerf|ITLInfraAirtime|ITLInfraCtl|ITLFwCrashRecords|ITLAWDLCoexAwdlAction|ITLAWDLCoexAwdlData'
snap() { ioreg -l -w0 -d1 | grep -E "\"($KEYS)\"" | red > $O/ioreg-$1.txt; }
if ifconfig en0 2>/dev/null | grep -q 'status: active'; then
  echo "en0 (Ethernet) is active: unplug it first - this test is AirDrop WITHOUT Ethernet." >&2; exit 1
fi
GW=$(route -n get default -ifscope en1 2>/dev/null | awk '/gateway/{print $2}')
[ -n "$GW" ] || { echo "en1 has no default gateway (Wi-Fi not joined?)" >&2; exit 1; }
grep -o 'itlaudit 0x[0-9a-f]*' <(ioreg -l -w0 -d1 | grep '"ITLAudit"') | tee $O/itlaudit.txt
snap idle-before
echo "Phase 1: idle baseline (ping 30 s + networkQuality, ~60 s). WAIT - do not start AirDrop/UC yet."
ping -i 0.2 -c 150 -b en1 $GW 2>&1 | tail -3 | red > $O/ping-idle.txt
networkQuality -I en1 -s -M 25 2>&1 | red > $O/nq-idle.txt
snap before
T0=$(date '+%Y-%m-%d %H:%M:%S')
printf '\a'; echo "=== GO === Phase 2 ($SECS s): NOW AirDrop a photo iPhone -> Mac, then Mac -> iPhone (Finder > AirDrop), then Universal Control."
ping -i 0.2 -c $((SECS * 5)) -b en1 $GW > $O/ping-airdrop-full.txt 2>&1 &
PP=$!
trap 'kill $PP 2>/dev/null' INT
sleep 30; networkQuality -I en1 -s -M 25 2>&1 | red > $O/nq-airdrop.txt
wait $PP; tail -3 $O/ping-airdrop-full.txt | red > $O/ping-airdrop.txt
awk '/icmp_seq/{split($0,a,"time=");t=a[2]+0; if(t>100)n++} END{print "replies over 100 ms: " n+0}' $O/ping-airdrop-full.txt >> $O/ping-airdrop.txt
rm -f $O/ping-airdrop-full.txt
snap after; T1=$(date '+%Y-%m-%d %H:%M:%S')
/usr/bin/log show --start "$T0" --end "$T1" --style compact --predicate \
  '(process == "sharingd" AND (category == "AirDrop" OR category == "AirDropNW" OR category == "AirDropNW.Discovery")) OR (process == "mDNSResponder" AND eventMessage CONTAINS "awdl0") OR (process == "kernel" AND (eventMessage CONTAINS "wifi-perf" OR eventMessage CONTAINS "AWDL" OR eventMessage CONTAINS "itlwm"))' \
  2>/dev/null | red > $O/log.txt
{
  echo "== $L $TS (Ethernet off)"; cat $O/itlaudit.txt
  echo "-- ping idle:"; cat $O/ping-idle.txt
  echo "-- ping during AirDrop:"; cat $O/ping-airdrop.txt
  echo "-- networkQuality idle / during:"; grep -E 'Uplink capacity|Downlink capacity' $O/nq-idle.txt; echo " /"; grep -E 'Uplink capacity|Downlink capacity' $O/nq-airdrop.txt
  echo "-- nekorx:"; grep -o 'nekorx [^"]*' $O/ioreg-after.txt
  echo "-- AWDL rx (before -> after):"; grep -hE 'CoexAwdl(Action|Data)' $O/ioreg-before.txt $O/ioreg-after.txt
  grep -o 'rx-summary[^;]*;[^;]*;[^;]*' $O/ioreg-after.txt
  echo "-- variant / ch149 rx (in-window/outside):"; grep -o 'nekovar [^;]*' $O/ioreg-after.txt; grep -o 'nekogo [^)]*)' $O/ioreg-after.txt; grep -o 'ITLAWDLFixDfs" = "[^"]*' $O/ioreg-after.txt | cut -c1-300; grep -o 'other-af cat[^;]*; force[^;]*; awdl gdata[^;]*' $O/ioreg-after.txt; grep -o 'ITLAWDLPktDiag" = "[^"]*' $O/ioreg-after.txt | cut -c1-400; grep -o 'ch149 rx[^;]*' $O/ioreg-before.txt $O/ioreg-after.txt
  echo "-- windows / ROC:"; grep -o 'ROC_CMD[^;]*;[^;]*' $O/ioreg-after.txt; grep -o 'frames in windows[^;]*' $O/ioreg-after.txt; grep -o 'listener queue done[^"]*' $O/ioreg-after.txt; grep -o 'peer AFs: [^;]*' $O/ioreg-after.txt
  echo "-- fw crashes:"; grep -o 'ITLFwCrashRecords" = "[^"]*' $O/ioreg-after.txt
  echo "-- AirDrop log:"; grep -E 'Ask failed|DNS Error|send-finish|transfers UPDATE|flow:child_failed|Finished|completed' $O/log.txt | cut -c1-220 | tail -15
} > $O/summary.txt
cat $O/summary.txt; echo "saved in $O"
