#!/bin/zsh
# Read-only post-boot check: kexts, CPU limits, AirDrop/AWDL, GT1, sleep, PCI dump. No sudo, no writes.
L=/usr/bin/log
echo "== boot: $(sysctl -n kern.boottime | sed 's/.*} //')"
echo "== kexts"; kextstat 2>/dev/null | grep -E "ForbiddenItlwm|ThinkBookHWPFix|XeGfx " | awk '{print $6,$7}'
echo "== CPU limits"; sysctl -n debug.hphwp.status 2>/dev/null | grep -E "MMIO_RAPL|LIMIT|PL1|PL2|EPP|ver" | head -12
echo "== AWDL"; ioreg -rd1 -c AirportItlwm 2>/dev/null | grep -E '"ITLAWDLFixDfs2"|ITLAWDLCoexUcast(OK|Failed)|ITLAWDLCoexScheduleKnown|CoexPeerSyncFrames' | sed -E 's/([0-9a-f]{2}:){5}[0-9a-f]{2}/MAC/g' | cut -c1-200
$L show --last boot --predicate 'eventMessage CONTAINS "Cache REMOVAL" OR eventMessage CONTAINS "handlePeerAddIndication"' 2>/dev/null | awk '/REMOVAL/{r++} /handlePeerAdd/{a++} END{print "peer adds",a+0,"removals",r+0}'
echo "== GT1/video"; $L show --last boot --predicate 'eventMessage CONTAINS "XeGfx" AND (eventMessage CONTAINS "GT1" OR eventMessage CONTAINS "M1 ct" OR eventMessage CONTAINS "wedged" OR eventMessage CONTAINS "submission enabled")' 2>/dev/null | cut -c1-200 | tail -12
echo "== sleep/wake"; pmset -g log | grep -E "^$(date +%Y-%m-%d).*(Sleep|Wake|DarkWake) " | tail -10
echo "== ACPI errors"; $L show --last boot --predicate 'eventMessage CONTAINS "ACPI Error" OR eventMessage CONTAINS "ACPI Exception"' 2>/dev/null | grep -c ACPI
echo "== s0ix pcidump"; $L show --last boot --predicate 'eventMessage CONTAINS "S0ix" AND eventMessage CONTAINS "aspm"' 2>/dev/null | cut -c1-200 | head -30
