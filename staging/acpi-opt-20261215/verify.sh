#!/usr/bin/env bash
# acpi-opt-20261215: read-only checks after a reboot (no sudo, writes nothing,
# reads no debug.* sysctl). Usage: bash verify.sh [--idle]   (--idle adds a
# 20 s package C-state / wakeup measurement; leave the machine alone for it)
HERE=$(cd "$(dirname "$0")" && pwd)
LOGF=$(mktemp "${TMPDIR:-/tmp}/acpiopt-verify.XXXXXX")
trap 'rm -f "$LOGF"' EXIT
echo "== boot-args (s0ix / aspm related)"
sysctl -n kern.bootargs | tr ' ' '\n' | grep -E 's0ix|nvmef' | paste -sd' ' -

echo "== ACPI messages this boot (AppleACPIPlatform)"
/usr/bin/log show --last boot --style compact \
  --predicate 'process == "kernel" AND sender == "AppleACPIPlatform"' > "$LOGF" 2>/dev/null
echo "LPSSD3 loaded: $(grep -q 'LPSSD3' "$LOGF" && echo yes || echo no);" \
     "MCHC: $(grep -q ' MCHC ' "$LOGF" && echo loaded || echo absent); SBUS: $(grep -q ' SBUS ' "$LOGF" && echo loaded || echo absent)"
echo "ACPI Error lines: $(grep -c 'ACPI Error' "$LOGF")   Exceptions: $(grep -c 'ACPI Exception' "$LOGF")   (before C2: 8 / 6, all lines doubled; after C2: 0 / 2 = only the PciConfig one)"
echo "RP01/RP06 Scope errors: $(grep -c 'Scope operator \[RP0[16]\]' "$LOGF")   (C2 target: 0)"
grep -E 'UA00|SPI0|SOD3|LPSSD3' "$LOGF" | grep -iE 'error|exception' | head -5

echo "== PCIe ASPM defaults (C4 / C5)"
ioreg -p IOService -l -w0 -r -c IOPCIDevice 2>/dev/null | python3 -I -c '
import re, sys
name = dbg = None
for line in sys.stdin:
    m = re.match(r"^[ |]*\+-o (\S+)\s+<class (\w+)", line)
    if m:
        name, dbg = (m.group(1), None) if m.group(2) == "IOPCIDevice" else (None, None)
        continue
    m = re.match(r"^[ |]*\"pcidebug\" = (.*)$", line)
    if m and name: dbg = m.group(1)
    m = re.match(r"^[ |]*\"pci-aspm-default\" = (.*)$", line)
    if m and name: print("  %-10s %-14s pci-aspm-default = %s" % (name, dbg, m.group(1)))
'
echo "  (C4: RP09@6 and its PXSX@0 = <02000000>; C5: RP05@1C / PXSX@0 no longer 0)"

echo "== NVMe / LAN health this boot"
/usr/bin/log show --last boot --style compact --predicate \
  'process == "kernel" AND (sender == "IONVMeFamily" OR sender == "NVMeFix" OR sender == "RealtekRTL8111")' 2>/dev/null \
  | grep -iE 'timeout|error|fail|reset|aspm' | tail -8
ifconfig en0 2>/dev/null | grep -E 'status|media'

echo "== S0ixStandby (pcidump needs D0; sleep figures need a lid sleep first)"
ioreg -rd1 -c S0ixStandby -w0 2>/dev/null | grep -E '^ *"(PCIe link PM[^"]*|PCI power state[^"]*|D3 devices|PCI-PM L1.2[^"]*|LPSS PCI[^"]*|TPM CRB|HDA[^"]*|AC RTC wake block|Sleep count|Last[^"]*|Residency[^"]*)"' | cut -c1-400
if [ -x "$HOME/hackintosh/src/S0ixStandby/macos/s0ix-status.sh" ] || [ -f "$HOME/hackintosh/src/S0ixStandby/macos/s0ix-status.sh" ]; then
  echo "   (full sleep report: bash ~/hackintosh/src/S0ixStandby/macos/s0ix-status.sh)"
fi

if [ "${1:-}" = "--idle" ]; then
  echo "== idle: package power / C-states (20 s), wakeups, interrupt sources"
  "$HOME/hackintosh/usb/cpu-freq/pl-tools/iorloop" 2000 10
  top -l 2 -s 3 -n 6 -o cpu -stats pid,command,cpu,idlew 2>/dev/null | tail -7   # IDLEW is cumulative
  "$HERE/tools/iorirq" 3000 1 20 | grep 'First Level'
fi
