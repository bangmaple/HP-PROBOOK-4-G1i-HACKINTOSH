#!/bin/zsh
# Proof test (works on 1.1.8 and 1.1.9, no sudo): run 'before', lid-sleep N minutes on battery, run 'after'.
# 1.1.8: DC ticks grow by ~sleep_s/5 and PL ticks by ~sleep_s/30 => thread_calls fire during sleep (proven wake source).
# 1.1.9: both stay ~flat during sleep; SLEEPQ sleeps/wakes count up.
F=${TMPDIR:-/tmp}/hphwp-ticks.txt
s=$(sysctl -n debug.hphwp.status)
dc=$(print -r -- $s | sed -nE 's/.*DC_PL4:.* ticks=([0-9]+).*/\1/p'); pl=$(print -r -- $s | sed -nE 's/^MSR_PL:.* ticks=([0-9]+).*/\1/p')
calls=$(print -r -- $s | sed -nE 's/.* calls=([0-9]+).* enforce_fix=([0-9]+).*/\1 \2/p')
now=$(date +%s)
if [ "${1:-}" = before ]; then echo "$now $dc $pl $calls" > $F; echo "saved: t=$now dc=$dc pl=$pl calls/enforce=$calls"; exit; fi
read t0 dc0 pl0 c0 e0 < $F; set -- $calls
echo "elapsed $((now-t0)) s: dc ticks +$((dc-dc0)) pl ticks +$((pl-pl0)) hook calls +$(($1-c0)) enforce_fix +$(($2-e0))"
print -r -- $s | grep SLEEPQ || true
pmset -g log | grep -E ' (Sleep|Wake|DarkWake) ' | tail -6
