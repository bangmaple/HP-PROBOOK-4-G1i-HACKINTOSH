#!/usr/bin/env bash
# After a lid-closed battery sleep on HPECWake 1.2.0: what each EC wake was and what the driver did.
#   bash verify.sh [minutes back, default 90]
# Run within ~1 h of the test (the kernel log keeps about an hour). Read-only, no sudo.
set -uo pipefail
M=${1:-90}
echo "== loaded"
kmutil showloaded --list-only 2>/dev/null | grep -i "local.hp.ECWake" || echo "HPECWake not loaded"
sysctl -n debug.hpecwake.status 2>/dev/null; echo
echo "== ioreg"
ioreg -l -w0 -r -c HPECWake | grep -E '"(Version|NotifyListeners|NotifyTotals|Resleep[A-Za-z]*|Resleeps|LastResleep|LastWakeNotifies|LastWakeGpe23|LastBatteryPercent|Cycles|Promotions|DarkStays|LastReason)"'
echo "== kernel log: one line per EC wake (last $M min)"
/usr/bin/log show --last ${M}m --predicate 'process == "kernel" AND eventMessage CONTAINS "HPECWake:"' --style compact 2>/dev/null | grep -v "^Timestamp"
echo "== pmset sleeps/wakes (last $M min)"
since=$(date -v-${M}M '+%Y-%m-%d %H:%M')
pmset -g log 2>/dev/null | awk -v s="$since" '/^20[0-9][0-9]-/ && substr($0,1,16) >= s' | grep -E "^[0-9-]+ [0-9:]+ [+-][0-9]{4} (Sleep|DarkWake|Wake) " | cut -c1-170
echo
echo "Expect on battery, lid closed: lines 'notify [BAT0 0x80 AC -.. LID -.. ...] ... -> LidClosed: stay dark / resleep',"
echo "DarkWake 'due to ECWK' followed by Sleep within ~3-5 s instead of 8-40 s. Lid open must still give 'Wake ... ECWK/Lid Open'."
