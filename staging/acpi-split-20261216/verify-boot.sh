#!/usr/bin/env bash
# acpi-split-20261216: run after the first boot with the new ACPI setup (read-only, no sudo).
#   bash verify-boot.sh
# Checks: OpenCore log (patches applied as tested, no DSDT injected, booted profile),
# kernel log (ACPI messages, injected tables, module-level block count, RTC single bank),
# devices that depend on the changed ACPI (Wi-Fi/CNVi, I2C touchpad, USB ports, battery,
# HPECWake replay, AWAC hidden).
HERE=$(cd "$(dirname "$0")" && pwd)
OCLOG_DIR=${OCLOG_DIR:-/Volumes/OCBOOT}
LOGF=$(ls -t "$OCLOG_DIR"/opencore-*.txt 2>/dev/null | head -1)
echo "== 1. OpenCore log"
if [ -n "$LOGF" ]; then
  python3 -I "$HERE/tools/check_bios.py" oclog "$LOGF" "$HERE/patches/patches.json"
else
  echo "   no opencore-*.txt on $OCLOG_DIR (file logging off?) - skipped"
fi

echo; echo "== 2. kernel log (this boot)"
/usr/bin/log show --last boot --style ndjson --predicate 'process == "kernel"' 2>/dev/null | python3 -I -c '
import sys, json, re
msgs = []; cur = None; last = None; tables = []; blocks = None; rtc1 = False
for l in sys.stdin:
    try: m = json.loads(l).get("eventMessage", "")
    except Exception: continue
    if m == last: continue
    last = m
    if m.startswith(("ACPI Error", "ACPI Exception", "ACPI Warning", "Firmware Error")):
        cur = [m]; msgs.append(cur); continue
    if cur is not None and (m.startswith((" ", "[", ",")) or len(m) < 60) and len(cur) < 12 and not m.startswith("ACPI:"):
        cur.append(m)
        if m.startswith(" (2016"): cur = None
        continue
    cur = None
    if re.match(r"(SSDT|DSDT) 0x", m) and ("HPHACK" in m or "DSDT" in m): tables.append(m.strip())
    b = re.search(r"Executed (\d+) blocks of module-level", m)
    if b: blocks = int(b.group(1))
    if "RTC: Only single RAM bank" in m: rtc1 = True
seen = {}
for x in msgs:
    k = re.sub(r"\(Node [0-9a-fx]+\)", "", " ".join(s.strip() for s in x))
    seen[k] = seen.get(k, 0) + 1
ok = lambda c: "OK " if c else "NO "
# Baseline of the 12-16 13:08 boot (before acpi-split): battery/AC polling hits 16-bit EC fields
# ~0.15 s after ACPI init, before ECEnabler is live. Not touched by acpi-split (same AML).
KNOWN = ("[EmbeddedControl]", "EC0.BTIX]", "\\_SB.BTIX]", "BAT0.BTIX]", "BAT0._BIX]", "AC.ACWT]",
         "EC0.BTST]", "\\_SB.BTST]", "BAT0.BTST]", "BAT0._BST]", "EC0._Q09]")
new = {k: n for k, n in seen.items() if not any(x in k for x in KNOWN)}
known = {k: n for k, n in seen.items() if k not in new}
print(f"   {ok(not new)} new ACPI Error/Exception/Warning messages: {len(new)} (offline model: 0)")
for k, n in new.items(): print(f"        NEW {n}x {k[:200]}")
print(f"   --  pre-existing battery/AC EC-polling messages (12-16 baseline: 11 unique, not related to acpi-split): {len(known)} unique")
names = " ".join(tables)
for t, need in (("RTCFIX", True), ("CNVWSTA", True), ("GPEMLC", True), ("ECREG", True), ("XOSI", True)):
    print(f"   {ok((t in names) == need)} SSDT {t} loaded: {t in names}")
gv2 = any("GPEMLC" in t and "00002000" in t for t in tables)
print(f"   {ok(gv2)} SSDT-GPEMLC is v2 (OEM revision 00002000): {gv2}")
tag = "OK " if blocks == 135 else "?? "
print(f"   {tag} module-level blocks executed: {blocks} (expected 135 = 132 before + RTCFIX + CNVWSTA + separate If (ECR1) block; offline model 131 -> 134)")
print(f"   {ok(rtc1)} \"RTC: Only single RAM bank\" (RTC IO length 2 active on macOS): {rtc1}")
for t in tables:
    if t.startswith("DSDT"): print(f"        {t}")
'

echo; echo "== 3. devices (baseline 2026-12-16: Wi-Fi en1, 2 I2C HID, 11 USB host ports (7 USB2 + 4 USB3), battery, HPECWake r 0x0, AppleRTC 1, AWAC 0)"
wifi=$(networksetup -listallhardwareports 2>/dev/null | grep -A1 'Hardware Port: Wi-Fi' | grep -o 'en[0-9]*')
echo "   Wi-Fi (CNVi CNVW) interface: ${wifi:-MISSING}"
echo "   I2C HID devices (touchpad/touchscreen, XOSI _CRS): $(ioreg -rc VoodooI2CHIDDevice -d1 2>/dev/null | grep -c '+-o')"
echo "   USB host ports (XHCI RHUB HSxx/SSxx): $(ioreg -rc AppleUSBHostPort -d1 2>/dev/null | grep -c '+-o') ($(ioreg -rc AppleUSB20XHCIPort -d1 2>/dev/null | grep -c '+-o') USB2 / $(ioreg -rc AppleUSB30XHCIPort -d1 2>/dev/null | grep -c '+-o') USB3)"
echo "   AppleRTC: $(ioreg -rc AppleRTC -d1 2>/dev/null | grep -c '+-o')   AWAC in IODeviceTree (must be 0): $(ioreg -p IODeviceTree -rn AWAC -d1 2>/dev/null | grep -c '+-o')"
echo "   battery:"; ioreg -rc AppleSmartBattery -w0 2>/dev/null | grep -E '"(ExternalConnected|IsCharging|CurrentCapacity|Temperature)" =' | sed 's/^ */      /'
echo "   HPECWake (ECRI tail replay incl. PRIT, must show r 0x0):"; sysctl -n debug.hpecwake.status 2>/dev/null | head -2 | sed 's/^/      /' || echo "      HPECWake not loaded"
echo; echo "Also check by hand: lid sleep/wake, AC unplug/replug (GPU clock not clamped), date/time correct after a Windows boot and no HP POST error 005 on the next cold boot."
