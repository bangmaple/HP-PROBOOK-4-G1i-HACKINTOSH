#!/bin/zsh
# Read-only post-boot check for SMCBatteryManager 1.3.10d5 (HP build). Prints no serials.
echo "== kext";  kextstat 2>/dev/null | grep -E "SMCBatteryManager|AppleSmartBatteryManager" | awk '{print $6, $7}'
echo "== VAC-T feature (needed for System Settings > Battery > Battery Health)"
ioreg -rd1 -c IOPMrootDomain -w0 | grep -o '"VAC-T"=[0-9]*' || echo "   VAC-T NOT published"
echo "== SMC keys (BDVT flag; power keys in watts; PCPT = CPU package from SMCProcessor)"
for k in BDVT PSTR PPBR PDTR VD0R ID0R ACID BCLM CH0B CH0C PCPT B0AC B0AV; do ~/hackintosh/tools/smc/smckeys $k 2>/dev/null; done
echo "== adapter details (expect Watts=rating, Current=rating/V, AdapterVoltage 20000 for >=45 W)"
ioreg -rn AppleSmartBattery -w0 | grep -E '"AdapterDetails"' | sed 's/SerialNumber"=[0-9]*/SerialNumber"=<redacted>/'
echo "== charge control (keys exist only with boot-arg -smcbmchg)"
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "charge control" OR eventMessage CONTAINS "charge inhibit" OR eventMessage CONTAINS "charge allowed" OR eventMessage CONTAINS "charge inhibited" OR eventMessage CONTAINS "CHGI"' 2>/dev/null | grep -v "log run" | tail -5
echo "== Psys detection (kernel log)"
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "Psys" OR eventMessage CONTAINS "RAPL power unit"' 2>/dev/null | grep -v "log run" | tail -3
echo "== powerd VAC-T state (expect no 'VAC-T unsupported' after this boot)"
/usr/bin/log show --last boot --predicate 'process == "powerd" AND eventMessage CONTAINS "VAC-T"' 2>/dev/null | grep -v "log run" | tail -2
pmset -g batt | tail -1
echo "Then open System Settings > Battery: expect 'Battery Health  Normal (i)'; (i) shows Maximum Capacity,"
echo "Optimized Battery Charging and Manage battery longevity. Check PSTR >= PCPT and, on battery, PSTR ~= PPBR."
