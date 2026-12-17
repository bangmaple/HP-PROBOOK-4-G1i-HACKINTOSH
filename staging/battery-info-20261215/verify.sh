#!/bin/zsh
# Read-only check after booting with SSDT-HPBATS v3.1. Never prints the battery serial (only its shape).
D=$(ioreg -rn AppleSmartBattery -w0 -a 2>/dev/null)
[ -n "$D" ] || { echo "AppleSmartBattery not found"; exit 1; }
print -r -- "$D" | python3 -I -c '
import plistlib, sys, re
d = plistlib.loads(sys.stdin.buffer.read())[0]
bd = d.get("BatteryData", {})
s = d.get("Serial", "")
shape = re.sub(r"[0-9]", "9", re.sub(r"[A-Za-z]", "A", s))
print("Serial shape     :", shape or "(empty)", " <- v3 expects digits only, no \" YYYY/MM/DD\"" )
print("BatteryData.Serial same shape:", re.sub(r"[0-9]","9",re.sub(r"[A-Za-z]","A",bd.get("Serial",""))) == shape)
print("DeviceName       :", d.get("DeviceName"), " (v3/v3.1: EC SBS DeviceName, RX03056 seen 16:40)")
print("Manufacturer     :", d.get("Manufacturer"), " (v3.1: EC SBS ManufacturerName only if name-like; HP supplier code 333-xx-xx-x -> Hewlett-Packard)")
print("ManufacturerData :", bytes(d.get("ManufacturerData", b"")).hex(), " (all 0 expected: EC has no lot/FW/HW/cell rev)")
print("Temperature      : %s dK = %.1f C" % (d.get("Temperature"), (d.get("Temperature", 2731) - 2731) / 10))
print("CycleCount/Design: %s / %s mAh" % (d.get("CycleCount"), d.get("DesignCapacity")))
print("AdapterDetails   :", d.get("AdapterDetails"), " (fixed by SMCBatteryManager ACID key, not ACPI)")
'
echo "== System Information view (serial masked)"
system_profiler SPPowerDataType 2>/dev/null | sed -n '/Battery Information/,/Charge Information/p' | sed -E 's/(Serial Number: ).*/\1<redacted>/'
echo "== SMC battery temperature keys"; ~/hackintosh/tools/smc/smckeys TB 2>/dev/null | head -4
echo "== ACPI errors/exceptions this boot (must not grow vs the previous boot)"
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "ACPI Error" OR eventMessage CONTAINS "ACPI Exception"' 2>/dev/null | grep -c ACPI
/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "BTIX" OR eventMessage CONTAINS "XRDE" OR eventMessage CONTAINS "XSTR" OR eventMessage CONTAINS "acpib"' 2>/dev/null | grep -v "log run" | head
