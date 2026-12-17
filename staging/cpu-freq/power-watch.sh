#!/bin/bash
# Watch what happens at an AC <-> battery switch. No root needed.
#   bash power-watch.sh [interval_s=0.25] [gt_line_every_n=8]
#   CPU column (usb/cpu-freq): CPUF=ior (default) | probe | off
#     ior   = hp-cpufreq --ior: per-cluster effective MHz (APERF/MPERF from Apple pmtelemetry IOReport, no root, no load),
#             C0 %, package/cores/GT watts, PL1/PL2/thermal limit events; refreshed every CPUF_MS (default 2000, min 1000).
#             (pmtelemetry does one Apple mp_cpus_call per sample - same kind SMCProcessor does every second;
#             NOT ThinkBookHWPFix/debug.arlhwp.)
#     probe = hp-cpufreq --line every gt_line_every_n samples: 40 ms single-thread IMUL burst (no kernel involvement;
#             shows how fast a core ramps from idle, but adds a little load)
# Writes ~/power-watch-YYYYmmdd-HHMMSS.log (also printed). Ctrl-C to stop.
# Columns: time src lpm xcpm_src thermal | GT act/min boost_floor boosts | cpu[...] | every n-th sample: full debug.xegfx_gt line.
#   cpu[P=<avg>/<max>MHz@<busy%> E=... LPE=... pkg=W cores=W gt=W c0any=% lim=...]  (ior)  or  cpu[steady/first MHz/core]  (probe)
# Plus a parallel `log stream` of power-source / AC / late-frame / GT-floor events, marked with '#'.
# SAFETY: never reads debug.arlhwp.* (ThinkBookHWPFix status = all-CPU mp_rendezvous_no_intrs; it panicked this
# machine on 2026-12-14 19:10). Only machdep.xcpm.*, debug.xegfx*, pmset/IOPS and the unified log are read.
# CPU EPP live value (only with ThinkBookHWPFix 1.1.2-hp, plain int read): sysctl debug.hphwp.epp_override
# Optional root cross-check of the CPU column (read-only):
#   sudo powermetrics -i 250 --samplers cpu_power,gpu_power,thermal | grep -E 'Package Power|CPU Power|GPU Power|P-Cluster HW active freq|E-Cluster HW active freq|pressure'
IV=${1:-0.25}; NM=${2:-8}
OUT="$HOME/power-watch-$(date +%Y%m%d-%H%M%S).log"
HERE="$(cd "$(dirname "$0")" && pwd)"
PW=/usr/local/bin/hp-powerwatch; [ -x "$PW" ] || PW="$HERE/hp-powerwatch"
sget(){ sysctl -n "$1" 2>/dev/null; }
CPUF=${CPUF:-ior}; CPUF_MS=${CPUF_MS:-2000}
CF=/usr/local/bin/hp-cpufreq; [ -x "$CF" ] || CF="$HERE/cpufreq"
[ -x "$CF" ] || { [ "$CPUF" != off ] && echo "# cpufreq tool not found ($CF) - CPU column off"; CPUF=off; }
CPUTMP=$(mktemp -t hpcpuf); CFPID=""
if [ "$CPUF" = ior ]; then
  "$CF" --ior "$CPUF_MS" 2>/dev/null | while IFS= read -r l; do printf '%s\n' "${l#* }" > "$CPUTMP.n" && mv -f "$CPUTMP.n" "$CPUTMP"; done &
  CFPID=$!
fi
cpucol() {
  case "$CPUF" in
    ior)   echo " cpu[$(cat "$CPUTMP" 2>/dev/null)]";;
    probe) [ $((n % NM)) -eq 0 ] && "$CF" --line > "$CPUTMP" 2>/dev/null; echo " $(cat "$CPUTMP" 2>/dev/null)";;
  esac
}

/usr/bin/log stream --style compact --predicate '(process == "powerd" AND (eventMessage CONTAINS "Power Source change" OR eventMessage CONTAINS "Settings change")) OR (sender == "XeGfxAccel" AND (eventMessage CONTAINS "composite finished" OR eventMessage CONTAINS "late frame" OR eventMessage CONTAINS "not idle")) OR (eventMessage CONTAINS "PMRD: clamshell") OR (sender == "XeGfx" AND eventMessage CONTAINS "GT min") OR (process == "corebrightnessd" AND eventMessage CONTAINS[c] "brightness") OR (sender == "AppleGraphicsPowerManagement")' 2>/dev/null \
  | while IFS= read -r l; do echo "# ${l:11:12} ${l:24}" | cut -c1-220; done >> "$OUT" &
LSPID=$!
trap 'kill $LSPID $CFPID 2>/dev/null; pkill -P $$ 2>/dev/null; rm -f "$CPUTMP" "$CPUTMP.n"; echo; echo "saved: $OUT"; exit 0' INT TERM

echo "# power-watch start $(date '+%F %T') iv=$IV gt_line_every=$NM cpu=$CPUF" | tee -a "$OUT"
n=0
while :; do
  read -r ms src < <("$PW" --once 2>/dev/null)
  if [ -z "$src" ]; then ms=$(($(date +%s)*1000)); src=$(pmset -g ps | head -1 | grep -q "AC Power" && echo ac || echo batt); fi
  line="$(date -r $((ms/1000)) +%H:%M:%S).$(printf %03d $((ms%1000)))"
  line="$line $src lpm=$(sget machdep.xcpm.lpm_enabled) xsrc=$(sget machdep.xcpm.power_source) therm=$(sget machdep.xcpm.cpu_thermal_level)/$(sget machdep.xcpm.gpu_thermal_level) gt=$(sget debug.xegfx_gt_act)/$(sget debug.xegfx_gt_min) bf=$(sget debug.xegfxaccel_iop_xe_boost_floor) nb=$(sget debug.xegfxaccel_iop_xe_boosts)$(cpucol)"
  if [ $((n % NM)) -eq 0 ]; then line="$line | $(sget debug.xegfx_gt | head -1)"; fi
  echo "$line" | tee -a "$OUT"
  n=$((n+1)); sleep "$IV"
done
