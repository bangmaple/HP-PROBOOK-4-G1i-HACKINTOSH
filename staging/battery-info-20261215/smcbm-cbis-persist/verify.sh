#!/bin/zsh
# Read-only post-boot check for SMCBatteryManager 1.3.10d1 (CBIS persist).
kextstat 2>/dev/null | grep -E "SMCBatteryManager|VirtualSMC \(" 
ioreg -rn AppleSmartBattery -w0 | grep -E '"(Temperature|DeviceName|Manufacturer|ExternalConnected|IsCharging|CycleCount)" ='
~/hackintosh/tools/smc/smckeys TB 2>/dev/null | head -2
echo "Unplug and replug the charger once (forces a static refresh), wait ~10 s, rerun: values above must stay the same,"
echo "TB0T must stay present, and no panic/'acpib' errors:"
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "acpib" OR eventMessage CONTAINS "SMCBatteryManager"' 2>/dev/null | grep -v "log run" | tail -5
