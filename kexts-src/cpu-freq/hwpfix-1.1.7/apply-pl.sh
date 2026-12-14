#!/bin/zsh
# apply-pl.sh - raise (or restore) the CPU package power limits at runtime. Needs HWPFix 1.1.7 for msr_pl1/2
# (1.1.6 already has mmio_pl1/2, max 120 W there). Run by the user with sudo. A reboot restores the firmware values
# unless the boot-args hphwp_pl1/hphwp_pl2 are set (1.1.7 then applies them itself, see README).
#   sudo zsh apply-pl.sh            PL1 45 W, PL2 64 W (both MSR 0x610 and the MMIO/MCHBAR copy), EPP equal on all cores
#   sudo zsh apply-pl.sh 35 60      custom PL1 PL2 (5..1024; 1024 1024 = ThrottleStop-style 'unlimited')
#   sudo zsh apply-pl.sh --off      firmware MSR values back (33/60), MMIO back to the values logged before the first apply,
#                                   epp_override -1
# Never touches MSR 0x601 (PL4 / VR current limit), PSys, pmset or Low Power Mode.
set -u
LOG=${0:A:h}/apply-pl.log
st() { sysctl -n debug.hphwp.status | grep -E 'MSR_610|LIMIT_REASONS|MSR_PL|MMIO_RAPL'; }
ver=$(sysctl -n debug.hphwp.version 2>/dev/null || echo 0)
[ "$ver" -ge 116 ] || { echo "HWPFix >= 1.1.6 needed (version=$ver)"; exit 1; }
if [ "${1:-}" = "--off" ]; then
  [ "$ver" -ge 117 ] && sysctl debug.hphwp.msr_pl1=33 debug.hphwp.msr_pl2=60 debug.hphwp.msr_pl1=-1 debug.hphwp.msr_pl2=-1
  m1=$(grep -m1 -o 'FIRST_MMIO PL1=[0-9]*' $LOG 2>/dev/null | cut -d= -f2); m2=$(grep -m1 -o 'FIRST_MMIO PL2=[0-9]*' $LOG 2>/dev/null | cut -d= -f2)
  [ -n "${m1:-}" ] && sysctl debug.hphwp.mmio_pl1=$m1
  [ -n "${m2:-}" ] && sysctl debug.hphwp.mmio_pl2=$m2
  [ "$ver" -ge 117 ] && sysctl debug.hphwp.mmio_pl1=-1 debug.hphwp.mmio_pl2=-1   # stop the 30 s enforcer
  sysctl debug.hphwp.epp_override=-1
  st; exit 0
fi
P1=${1:-45}; P2=${2:-64}
{ echo "== $(date) apply $P1/$P2"; st; } >> $LOG
mm=$(sysctl -n debug.hphwp.status | grep -m1 '^MMIO_RAPL\[')
if [ -n "$mm" ] && ! grep -q FIRST_MMIO $LOG; then
  echo "FIRST_MMIO PL1=$(echo $mm | sed -E 's/.*\(PL1=([0-9]+)W.*/\1/') PL2=$(echo $mm | sed -E 's/.*,PL2=([0-9]+)W.*/\1/')" >> $LOG
fi
[ "$ver" -ge 117 ] && sysctl debug.hphwp.msr_pl2=$P2 debug.hphwp.msr_pl1=$P1
if [ -n "$mm" ]; then sysctl debug.hphwp.mmio_pl2=$P2 debug.hphwp.mmio_pl1=$P1; else echo "MMIO RAPL not readable this boot: MSR only"; fi
# under a power limit HWP gives the budget to the cores with the lowest EPP (measured: EPP 0x00 cores 4.1-4.3 GHz,
# 0x30 cores 1.7-1.8 GHz, 0xC8 E-module 0.4-1.6 GHz). One EPP for every core shares it evenly.
sysctl debug.hphwp.epp_override=${EPP:-32}
{ echo "-- after"; st; } | tee -a $LOG
