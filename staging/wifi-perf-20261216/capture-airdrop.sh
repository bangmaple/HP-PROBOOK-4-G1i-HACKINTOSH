#!/bin/zsh
# wifi-perf v2: capture one AirDrop attempt (no sudo). Usage:
#   zsh capture-airdrop.sh <label>      then within 90 s: open Finder > AirDrop and send/receive with the iPhone
# Writes ~/hackintosh/usb/wifi-perf-20261216/hw-test-<label>-<ts>/ (MACs and device names redacted).
set -u
D=${0:A:h}; L=${1:-test}; TS=$(date +%Y%m%d-%H%M%S); O=$D/hw-test-$L-$TS; mkdir -p $O
red() { perl -pe 's/([0-9a-f]{2}:){5}[0-9a-f]{2}/<mac>/gi; s/bangmaple[ _-]?\w*/<device>/gi; s/name:[^ ,]+( iphone)?/name:<dev>/gi'; }
snap() {
  ioreg -l -w0 -d1 | grep -E '"(ITLAudit|ITLInfraAirtime|ITLAWDLFixDfs2|ITLAWDLFixDfs2Roc|ITLAWDLWinDiag|ITLAWDLFollow|ITLInfraCtl|ITLFwCrashRecords|ITLInfraPerf)"' | red > $O/ioreg-$1.txt
  { ifconfig en0 | grep -E 'status|media'; ifconfig awdl0 | grep -E 'flags|status'; route -n get default | grep interface; } > $O/links-$1.txt 2>&1
}
T0=$(date '+%Y-%m-%d %H:%M:%S'); snap before
echo "Now try AirDrop (Finder > AirDrop, iPhone share sheet). Capturing 90 s..."; sleep 90
snap after; T1=$(date '+%Y-%m-%d %H:%M:%S')
/usr/bin/log show --start "$T0" --end "$T1" --style compact --predicate \
  '(process == "sharingd" AND (category == "AirDrop" OR category == "AirDropNW" OR category == "AirDropNW.Discovery" OR subsystem == "com.apple.network")) OR (process == "mDNSResponder" AND (eventMessage CONTAINS "awdl0" OR category == "D2D")) OR (process == "rapportd" AND eventMessage CONTAINS[c] "airdrop") OR (process == "kernel" AND eventMessage CONTAINS "wifi-perf")' \
  2>/dev/null | red > $O/log.txt
grep -cE 'awdl0' $O/log.txt | sed 's/^/awdl0 mDNS lines: /' > $O/summary.txt
grep -E 'Ask failed|resolver:receive_dns|DNS Error|send-finish|transfers UPDATE|flow:child_failed|connected' $O/log.txt | cut -c1-260 | tail -20 >> $O/summary.txt
grep -o '"ITLAudit" = "[^"]*' $O/ioreg-after.txt | grep -o 'wired link [^;]*' >> $O/summary.txt
grep -o 'infra-airtime[^;]*' $O/ioreg-after.txt >> $O/summary.txt
cat $O/summary.txt; echo "saved in $O"
