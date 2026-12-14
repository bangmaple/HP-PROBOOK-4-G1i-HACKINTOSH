#!/bin/bash
# Raise the firmware's MMIO RAPL package limit (needs ThinkBookHWPFix 1.1.4-hp loaded). Runtime only: nothing is
# persisted; a reboot returns to the firmware value. Never touches Low Power Mode, pmset, NVRAM or debug.arlhwp.
#   sudo bash apply-mmio-pl.sh            PL1 25 W, PL2 45 W (conservative first step on the 60 W charger)
#   sudo bash apply-mmio-pl.sh 33 60      match MSR 0x610 (33/60 W)
#   sudo bash apply-mmio-pl.sh --restore  write back the values read before the first change (saved file)
#   bash apply-mmio-pl.sh --show          no root: print the MMIO/MSR limit lines
set -euo pipefail
S=/var/run/hp-mmio-pl.orig
show() { sysctl -n debug.hphwp.status | grep -E 'MSR_610|MMIO_RAPL|LIMIT_NOW'; }
[ "$(sysctl -n debug.hphwp.version 2>/dev/null || echo 0)" -ge 114 ] || { echo "ThinkBookHWPFix 1.1.4-hp not loaded" >&2; exit 1; }
[ "${1:-}" = --show ] && { show; exit 0; }
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
line=$(sysctl -n debug.hphwp.status | grep MMIO_RAPL)
echo "$line" | grep -q 'unavailable' && { echo "MMIO RAPL unavailable: $line" >&2; exit 1; }
echo "$line" | grep -q 'lock=1' && { echo "MMIO RAPL is locked by firmware - cannot change: $line" >&2; exit 1; }
cur1=$(echo "$line" | sed -n 's/.*(PL1=\([0-9]*\)W.*/\1/p'); cur2=$(echo "$line" | sed -n 's/.*,PL2=\([0-9]*\)W.*/\1/p')
if [ "${1:-}" = --restore ]; then
  [ -f "$S" ] || { echo "no saved values ($S)"; exit 1; }
  read -r o1 o2 < "$S"; sysctl -w debug.hphwp.mmio_pl1="$o1" debug.hphwp.mmio_pl2="$o2"; rm -f "$S"; show; exit 0
fi
P1=${1:-25}; P2=${2:-45}
[ -f "$S" ] || echo "$cur1 $cur2" > "$S"
echo "before: PL1=${cur1}W PL2=${cur2}W (saved in $S)"
sysctl -w debug.hphwp.mmio_pl1="$P1" debug.hphwp.mmio_pl2="$P2"
show
