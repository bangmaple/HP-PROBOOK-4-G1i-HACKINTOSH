#!/bin/zsh
# Read-only, no sudo. Per-core / package / GT idle residency across ONE sleep (pmtelemetry IOReport deltas).
#   zsh sleep-cores.sh before     right before closing the lid
#   zsh sleep-cores.sh after      right after the wake (same boot)
# Saves to results/. Looks for: a CPU with C0 or C1 time during the sleep (C1 = 100 - C0 - C6 - C7),
# PKG_GT_C0_ANY > 0 (GT not in RC6), and which package C-state was reached.
HERE=${0:A:h}; R=$HERE/results; mkdir -p $R
case "$1" in
before) $HERE/tools/s0ix-cores save $R/snap-before.txt ;;
after)
  out=$R/$(date +%Y%m%d-%H%M%S)-sleep-cores.txt
  { echo "cpu.signature $(sysctl -n machdep.cpu.signature); xcpm deep idle: $(sysctl -n machdep.xcpm.deep_idle_last_stats)"
    ioreg -r -c S0ixStandby -w0 -d1 | grep -E '"(HP patches|ARL MWAIT leaf 5|Last halt C-state percent|Last halt TSC ticks|Last C-state percent|Last 0xE2 at sleep)"'
    $HERE/tools/s0ix-cores diff $R/snap-before.txt
    pmset -g log | grep -E " (Sleep|Wake|DarkWake) " | tail -6
  } | tee $out; echo "saved $out" ;;
*) echo "usage: zsh sleep-cores.sh before|after"; exit 1 ;;
esac
