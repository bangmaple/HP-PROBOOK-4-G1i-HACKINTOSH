#!/bin/zsh
# after-sleep-report.sh: read-only snapshot after a test sleep. No sudo needed (read-only).
#   zsh after-sleep-report.sh [label]      -> ~/hackintosh/usb/sleep-audit-20261215/results/sleep-<label>-<time>/
# Run it within ~10 min of opening the lid: kernel logs on this machine are only kept for about an hour.
L=${1:-test}; O=$HOME/hackintosh/usb/sleep-audit-20261215/results/sleep-$L-$(date +%m%d-%H%M%S); mkdir -p $O
red() { sed -E 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/<mac>/g; s/[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}/<uuid>/g'; }
pmset -g log | awk '$4 ~ /^(Sleep|Wake|DarkWake|Failure)$/ || /Wake Requests|Failure|Sleep Service/' | grep -v Assertions | tail -30 > $O/pmset-events.txt
pmset -g batt > $O/batt.txt; pmset -g assertions | head -40 > $O/assertions.txt
ioreg -rw0 -c S0ixStandby -d1 | red > $O/s0ix.txt
ioreg -rd1 -c IOPMrootDomain -w0 | grep -E 'Clamshell|Wake Type|Wake Reason|SleepDisabled' > $O/rootdomain.txt
ioreg -rw0 -c XeGfxResident -d1 | grep XeGfxPM > $O/xegfx-pm.txt
ioreg -rw0 -c XeGfxIntelKMSFramebuffer -d1 | grep -E 'XeGfxFb' >> $O/xegfx-pm.txt
ioreg -rw0 -c XeGfxExtFramebuffer -d1 | grep -E 'XeGfxFb|XeGfxExt' >> $O/xegfx-pm.txt
sysctl -n debug.xegfxaccel_x3 >> $O/xegfx-pm.txt 2>/dev/null
ioreg -rw0 -c HPECWake -d1 | grep -E 'Cycles|Promotions|LastReason|Spurious' > $O/hpecwake.txt
sysctl -n debug.hpecwake.status >> $O/hpecwake.txt 2>/dev/null
sysctl -n debug.hphwp.status > $O/hphwp.txt 2>/dev/null
ioreg -rn AppleSmartBattery -w0 | grep -E '"(FullyCharged|IsCharging|ExternalConnected|CurrentCapacity|MaxCapacity)"' > $O/battery.txt
ioreg -rw0 -c AirportItlwm -d1 | grep -E 'ITLInfraPerf|ITLFw|LMAC|Restart' | red | cut -c1-300 > $O/wifi.txt
system_profiler SPDisplaysDataType 2>/dev/null | grep -E '^        [A-Z]|Online|Main Display|Resolution' > $O/displays.txt
LAST=$(grep -E ' (Wake|DarkWake) ' $O/pmset-events.txt | tail -1 | cut -c1-19)
if [ -n "$LAST" ]; then
  S=$(date -j -v-5M -f "%Y-%m-%d %H:%M:%S" "$LAST" "+%Y-%m-%d %H:%M:%S"); E=$(date -j -v+3M -f "%Y-%m-%d %H:%M:%S" "$LAST" "+%Y-%m-%d %H:%M:%S")
  /usr/bin/log show --start "$S" --end "$E" --style compact --predicate 'process == "kernel" AND (eventMessage CONTAINS[c] "sleep" OR eventMessage CONTAINS[c] "wake" OR eventMessage CONTAINS "XeGfx" OR eventMessage CONTAINS "S0ix" OR eventMessage CONTAINS "PMRD" OR eventMessage CONTAINS[c] "took" OR eventMessage CONTAINS[c] "timeout" OR eventMessage CONTAINS "head-5" OR eventMessage CONTAINS "HPEC" OR eventMessage CONTAINS[c] "itlwm" OR eventMessage CONTAINS "ACPI")' 2>/dev/null | red > $O/kernel-around-wake.txt
  /usr/bin/log show --start "$S" --end "$E" --style compact --predicate 'process == "powerd" OR process == "WindowServer"' 2>/dev/null | grep -iE "fail|timeout|wake|sleep|clamshell" | red | tail -300 > $O/powerd-ws.txt
fi
ls -t /Library/Logs/DiagnosticReports/ | grep -iE 'panic|sleep|wake|WindowServer' | head -5 > $O/new-reports.txt
echo "== $O"; cat $O/pmset-events.txt | tail -8
grep -E '"(Sleep count|Last residency us|Last TSC ticks|Last C-state percent|ARL C-state probe|Battery full state|Last wake)' $O/s0ix.txt | cut -c1-220
cat $O/xegfx-pm.txt; cat $O/hpecwake.txt | head -4; cat $O/battery.txt
echo "kernel lines kept: $(wc -l < $O/kernel-around-wake.txt 2>/dev/null)"; grep -ciE "Failure|timed out|took [0-9]{4,} ms|STILL BUSY|resume FAILED|suspend FAILED|wedged 0x[1-9]" $O/kernel-around-wake.txt 2>/dev/null
echo "Optional: bash ~/hackintosh/downloads/s0ixstandby-src-0105-*/macos/s0ix-status.sh > $O/s0ix-status.txt"
