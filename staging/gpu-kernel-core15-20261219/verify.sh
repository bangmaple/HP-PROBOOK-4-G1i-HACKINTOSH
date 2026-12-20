#!/bin/bash
# verify.sh: no sudo.  After the reboot into core15 (and, if installed, XeMTL 4acde32e without the sync flag).
#   bash verify.sh          status, first-bind cost + stage split, IOSurface race, commit throughput
# Expectations (before = core14 e0bd6aaf + XeMTL 601ea68b + flag, measured 2026-12-19):
#   newbo 24/32/64 MB new private buffer: before 14.8/20.5/37.7 ms; after: lower by the cond_resched share
#     (expected ~10-20 %, not proven); debug.xegfx_shmem_t then says where the rest goes.
#   race (flag hidden): before 601ea68b 14 stale / 20000; after 4acde32e: 0 stale, 0 early_scheduled.
#   surfbench (Chrome-like loop): flag on ~130-220 fps, flag off 250-320 fps when CPU and GPU work overlap.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; T="$HERE/tools"
bash "$HERE/install-core15.sh" status
bash "$HERE/install-userland-sync.sh" status
snap() { sysctl -n debug.xegfx_shmem_t 2>/dev/null; }
echo "== 1. new private buffer per submit (first bind), with the per-stage split of exactly this run"
A=$(snap); "$T/newbo" 0 0 2>&1 | grep -v 'shader cache'; B=$(snap)
if [ -n "$A" ]; then
  echo "-- debug.xegfx_shmem_t after (cumulative since boot; compare with the before snapshot):"; echo "$B"
  echo "-- before:"; echo "$A"
else echo "(debug.xegfx_shmem_t absent: core15 not loaded)"; fi
echo "== 2. IOSurface producer/consumer race, app sync flag hidden from the test processes, 8000 iterations"
for s in 0 256; do
  for i in $(seq 1 20); do DYLD_INSERT_LIBRARIES="$T/ebspy.dylib" sandbox-exec -f "$T/nosync.sb" "$T/hostrace" 200 $s 0 2>&1; done |
    awk -v s=$s '/early_scheduled/{e+=$NF} /^RESULT/{it+=$3; st+=$5} END{printf "spin %3d: iters %d stale %d early_scheduled %d (expected 0 / 0)\n", s, it, st, e}'
done
sysctl -n debug.xegfx_uhold 2>/dev/null | grep 'surf sync' || true
echo "== 3. Chrome-like commit loop (3 ms CPU + GPU work writing an IOSurface each frame)"
for g in 0 2048; do
  echo -n "flag as installed: "; "$T/surfbench" 300 $g 3000 2>&1 | grep surfbench
  echo -n "flag hidden:       "; sandbox-exec -f "$T/nosync.sb" "$T/surfbench" 300 $g 3000 2>&1 | grep surfbench
done
cat <<'EOF'
== optional A/B (sudo, runtime, no reboot; put the defaults back afterwards):
  sudo sysctl debug.xegfx_cond_resched=1 ; bash verify.sh   # core14 yield per page: newbo should get slower again
  sudo sysctl debug.xegfx_cond_resched=0                    # core15 default
  sudo sysctl debug.xegfx_shmem_zcheck=1 ; tools/newbo 0 0 ; sysctl debug.xegfx_shmem_t ; sudo sysctl debug.xegfx_shmem_zcheck=0
      # "not already zero" 0 over thousands of runs = IOKit zero-fills these buffers, so the shim's memset is a 2nd zero
  sudo sysctl debug.xegfx_surf_sync=0 ; (section 2 again) ; sudo sysctl debug.xegfx_surf_sync=2
      # kernel fence off + flag hidden: stale reads expected (both protections off); 2 = core15 default
EOF
