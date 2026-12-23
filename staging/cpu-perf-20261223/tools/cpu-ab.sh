#!/bin/bash
# CPU A/B test. The USER runs it: once on AC, once on battery.   sudo ./cpu-ab.sh [--fan] | ./cpu-ab.sh --dry-run
#  default: debug.hphwp.epp_valid 0 vs 1 (is the EPP chosen in the HP app honoured by the CPU?), order A B B A A B
#  --fan  : debug.hpfan.mode current vs 7 (HP's own Performance fan table when hot), order A B B A. AC only.
# Limits: stops a load at package 103 C (two reads 250 ms apart), 10 min total, battery >= 40 %, aborts when the power
# source changes. Every knob it changes is restored on exit, Ctrl-C included. Close heavy apps and leave the Mac alone.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"; AB="$HERE/cpuab"; FREQ=/usr/local/bin/hp-cpufreq
FAN=0; DRY=0
for a in "$@"; do case "$a" in --fan) FAN=1;; --dry-run) DRY=1;; *) echo "usage: cpu-ab.sh [--fan] [--dry-run]"; exit 2;; esac; done
get() { /usr/sbin/sysctl -n "$1" 2>/dev/null; }
src() { /usr/bin/pmset -g batt | /usr/bin/sed -n "1s/.*'\(.*\)'.*/\1/p"; }
soc() { /usr/bin/pmset -g batt | /usr/bin/sed -n 's/.*[^0-9]\([0-9]*\)%;.*/\1/p' | head -1; }
temp() { get debug.hphwp.status | LC_ALL=C /usr/bin/sed -n 's/.* pkg=\([0-9]*\)C.*/\1/p' | head -1; }
die() { echo "STOP: $*"; exit 1; }
[ -x "$AB" ] || die "missing $AB"
SRC0="$(src)"; T0="$(temp)"
[ -n "$T0" ] || die "no package temperature from debug.hphwp.status"
if [ $FAN = 1 ]; then
  KNOB=debug.hpfan.mode; A="$(get $KNOB)"; B=7; SEQ="A B B A"
  [ "$SRC0" = "AC Power" ] || die "--fan is for AC only"
  [ "$A" = 1 ] || die "debug.hpfan.mode is '$A', expected 1 (iStat Menus fan control must be on System)"
else
  KNOB=debug.hphwp.epp_valid; A=0; B=1; SEQ="A B B A A B"
fi
OLD="$(get $KNOB)"
if [ -z "$OLD" ]; then echo "note: $KNOB not present (HWPFix 1.2.4 not running): measuring the current configuration only"; KNOB=""; SEQ="A A"; fi
echo "source=$SRC0 soc=$(soc)% pkg=${T0}C hwpfix=$(get debug.hphwp.version) epp_override=$(get debug.hphwp.epp_override) mmio_pl1=$(get debug.hphwp.mmio_pl1) mmio_pl2=$(get debug.hphwp.mmio_pl2) max_floor=$(get debug.hphwp.max_floor) knob=${KNOB:-none} was=${OLD:-n/a} A=$A B=$B order: $SEQ"
if [ $DRY = 1 ]; then echo "dry run: nothing changed, no load"; exit 0; fi
if [ "$SRC0" != "AC Power" ] && [ "$(soc)" -lt 40 ]; then die "battery below 40 %"; fi
[ -z "$KNOB" ] || [ "$(id -u)" = 0 ] || die "run with sudo (it switches $KNOB)"
restore() {
  trap - EXIT INT TERM HUP
  [ -n "${w:-}" ] && kill "$w" 2>/dev/null   # stop our own load on Ctrl-C
  if [ -n "$KNOB" ]; then /usr/sbin/sysctl "$KNOB=$OLD" >/dev/null; echo "restored $KNOB=$(get $KNOB) (was $OLD)"; fi
  if [ $FAN = 1 ]; then sleep 2; get debug.hpfan.status | tr '|' '\n' | /usr/bin/grep -i 'table'; fi
}
trap restore EXIT; trap 'exit 130' INT TERM HUP
SECONDS=0; w=""
check() { [ "$(src)" = "$SRC0" ] || die "power source changed"; [ $SECONDS -lt 600 ] || die "10 min limit"; }
cool() { local i t; for i in $(seq 1 20); do t="$(temp)"; [ -n "$t" ] && [ "$t" -lt 80 ] && return; sleep 1; done; echo "  (still ${t}C after 20 s: background load?)"; }
n=0
for p in $SEQ; do
  n=$((n+1)); check
  if [ -n "$KNOB" ]; then
    v=$A; [ $p = B ] && v=$B
    /usr/sbin/sysctl "$KNOB=$v" >/dev/null || die "cannot set $KNOB=$v"
    [ "$(get $KNOB)" = "$v" ] || die "$KNOB did not take $v"
  fi
  cool; echo "== phase $n $p ${KNOB:-current}${KNOB:+=$v} pkg=$(temp)C load=$(get vm.loadavg)"
  if [ $FAN = 0 ]; then "$AB" burst 8 --stop 103; "$AB" run 1 6 --stop 103; cool; check; L=15; else L=40; fi
  "$AB" run 16 $L --stop 103 & w=$!
  sleep 3; [ -x $FREQ ] && $FREQ --ior $(( (L-5)*1000 )) 1 | /usr/bin/sed 's/^/  /'
  wait $w; w=""; check
  [ $FAN = 1 ] && get debug.hpfan.status | tr '|' '\n' | /usr/bin/grep -E 'FRDC|table'
done
echo "done in ${SECONDS}s. Compare A and B lines; a difference smaller than the A-to-A spread is noise."
