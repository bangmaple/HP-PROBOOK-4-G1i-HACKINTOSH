#!/usr/bin/env bash
# After a reboot: ACPI messages of this boot (kernel log lines are logged twice and
# split into fragments; this joins each message and counts it once).
LOG=/usr/bin/log
$LOG show --last boot --style ndjson --predicate 'process == "kernel"' 2>/dev/null | python3 -I -c '
import sys, json
msgs = []; cur = None; last = None; tables = []
for l in sys.stdin:
    try: m = json.loads(l).get("eventMessage", "")
    except Exception: continue
    if m == last: continue          # every line is printed twice
    last = m
    if m.startswith(("ACPI Error", "ACPI Exception", "ACPI Warning", "Firmware Error")):
        cur = [m]; msgs.append(cur); continue
    if cur is not None and (m.startswith((" ", "[", ",")) or len(m) < 60) and len(cur) < 12 and not m.startswith("ACPI:"):
        cur.append(m)
        if m.startswith(" (2016"): cur = None
        continue
    cur = None
    if "HPHACK" in m and ("ECREG" in m or "GPEMLC" in m): tables.append(m.strip())
seen = {}
for x in msgs:
    k = " ".join(s.strip() for s in x); k = __import__("re").sub(r"\(Node [0-9a-fx]+\)", "", k)
    seen[k] = seen.get(k, 0) + 1
print("ACPI messages this boot (unique):", len(seen))
for k, n in seen.items(): print(f"  {n}x {k[:220]}")
print("SSDT-ECREG loaded :", any("ECREG" in t for t in tables))
print("SSDT-GPEMLC loaded:", any("GPEMLC" in t for t in tables))
ec = any("EC0" in k or "EmbeddedControl" in k for k in seen); gpe = any("\\_GPE:" in k for k in seen)
print("E1 EC0._REG chain gone:", not ec)
print("E2 \\_GPE warnings gone :", not gpe)
pci = any("PciConfig" in k for k in seen)
print("PciConfig exception (expected, cosmetic):", pci)
'
echo "HPECWake (must still replay the ECRI tail incl. PRIT, r 0x0):"; sysctl -n debug.hpecwake.status 2>/dev/null || echo "  HPECWake not loaded!"
echo "Battery:"; ioreg -rc AppleSmartBattery -w0 2>/dev/null | grep -E '"(ExternalConnected|IsCharging|CurrentCapacity|MaxCapacity|DesignCapacity|Temperature)" =' | sed 's/^ */  /'
