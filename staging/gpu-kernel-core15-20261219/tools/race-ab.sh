#!/bin/bash
# race-ab.sh RUNS ITERS SPIN MODE: repeat hostrace; MODE on = app sync flag visible, off = flag hidden from the
# processes (sandbox deny of that one path), offsched = off + XEMTL_SCHEDULE_AFTER_SURFACE_WRITES=1.
# Prints total iterations, stale GPU reads, and the producer's mean commit+waitUntilScheduled time.
H="$(cd "$(dirname "$0")" && pwd)"; R=$1 I=$2 S=$3 M=$4
run() { case $M in on) "$H/hostrace" $I $S 0;; off) sandbox-exec -f "$H/nosync.sb" "$H/hostrace" $I $S 0;;
  offsched) XEMTL_SCHEDULE_AFTER_SURFACE_WRITES=1 sandbox-exec -f "$H/nosync.sb" "$H/hostrace" $I $S 0;; esac 2>&1; }
for i in $(seq 1 $R); do run; done | awk -v m=$M -v s=$S '/^RESULT/{it+=$3; st+=$5} /^producer:/{c+=$4; n++}
  END{printf "mode %-8s spin %4d iters %6d stale %3d commit_ms %.3f\n", m, s, it, st, n?c/n:0}'
