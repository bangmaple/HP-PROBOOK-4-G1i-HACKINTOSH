#!/bin/bash
# loadtest.sh: show where XNU places N spinning threads under different policies.
# No root. Each case: start N `yes` processes with a policy, sample per-CPU load 10 s, kill them.
# usage: bash loadtest.sh [seconds]   (default 10)
T=${1:-10}; D=$(cd "$(dirname "$0")" && pwd)
run(){ # $1 label  $2 N  $3.. launcher prefix
  local label=$1 n=$2; shift 2; local pids=()
  for ((i=0;i<n;i++)); do "$@" yes >/dev/null & pids+=($!); done
  sleep 1; echo "== $label (n=$n)"; "$D/cpuload" "$T" 1 | tail -1
  kill "${pids[@]}" 2>/dev/null; wait 2>/dev/null; sleep 3; }
echo "# cpu map: P=0,1,10-13  E=2-9  LP-E=14,15 (debug.hphwp.status)"
echo "# cpu:    0   1   2   3   4   5   6   7   8   9  10  11  12  13  14  15"
run "baseline idle" 0 env
run "normal"            2 env
run "nice 20"           2 nice -n 20
run "taskpolicy -b (darwinbg/background QoS)" 2 taskpolicy -b
run "taskpolicy -c background" 2 taskpolicy -c background
run "normal"            6 env
run "normal"            8 env
run "taskpolicy -b"     8 taskpolicy -b
run "normal"           12 env
