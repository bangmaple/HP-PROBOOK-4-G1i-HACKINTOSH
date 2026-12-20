#!/bin/bash
# verify.sh: no sudo.  After the reboot into core18.
#   bash verify.sh                 status, trim on the live desktop, pool still serves newbo, idle drain, regression
#   bash verify.sh pressure [MB]   also: raise memory pressure to warn with tools/pressure (up to MB, default
#                                  RAM - 2 GB) while newbo keeps the pool busy; the pool must empty and refuse puts.
# Before (core17 e280bd2b, 12-19 22:5x): pool held ~126 of 128 MB on a live desktop for good, no pressure hook.
# Expected (NOT proven, needs core18 loaded): desktop pool = the per-second working set (a few MB); newbo 64 MB
# still served from the pool (~13 ms); under pressure warn: holds 0 pages, pressure ticks > 0, puts refused.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; T17="$HERE/../gpu-kernel-core17-20261219/tools"
pool() { sysctl -n debug.xegfx_shmem_t | grep -E '^core1[78] pool'; }
holds() { sysctl -n debug.xegfx_shmem_t | sed -n 's/^core17 pool: .* holds \([0-9]*\) pages.*/\1/p'; }
bash "$HERE/install-core18.sh" status
case "$(sysctl -n debug.xegfx_build 2>/dev/null)" in core18*) ;; *) echo "core18 is not loaded: stop"; exit 1 ;; esac
echo "== 1. live desktop: pool size over 5 s (core17 held ~32000 pages = 126 MB; expect the working set only)"
for i in 1 2 3 4 5; do echo "  t+${i}s holds $(holds) pages ($(( $(holds) / 256 )) MB)"; sleep 1; done
pool
echo "== 2. newbo 64 MB: still served from the pool (core17: ~13 ms, most pages on the pool path)"
bash "$T17/agebench.sh" 3072 1 2>&1 | grep -v 'shader cache'
echo "== 3. idle: within 2 s of newbo ending the pool is back to the desktop working set"
sleep 2; echo "  holds $(holds) pages"; pool
echo "== 4. regression: rendering with fresh (often recycled) buffers"
for t in rtest drawbench; do
  if [ -x "$HERE/../gpu-kernel-core15-20261219/tools/$t" ]; then
    echo "-- $t"; "$HERE/../gpu-kernel-core15-20261219/tools/$t" 2>&1 | grep -v 'shader cache' | tail -12
  fi
done
if [ "${1:-}" = pressure ]; then
  MAX=${2:-$(( $(sysctl -n hw.memsize) / 1048576 - 2048 ))}
  echo "== 5. memory pressure: tools/pressure up to $MAX MB, held 20 s, newbo running meanwhile"
  echo "   (other apps may be compressed/swapped while it runs; it stops at warn, never critical)"
  "$HERE/tools/pressure" "$MAX" 20 & P=$!
  ( while kill -0 $P 2>/dev/null; do "$T17/newbo" 64 0 >/dev/null 2>&1; done ) & N=$!
  while kill -0 $P 2>/dev/null; do
    echo "  level $(sysctl -n kern.memorystatus_vm_pressure_level) holds $(holds) | $(sysctl -n debug.xegfx_shmem_t | grep '^core18' | sed 's/.*pressure level/level/')"
    sleep 2
  done
  wait $P; kill $N 2>/dev/null; wait $N 2>/dev/null
  echo "   expect while level >= 2: holds 0, pressure ticks > 0, cooldown > 0 ms, puts refused rising"
  pool
  echo "== 6. after the 30 s cooldown the pool works again"
  sleep 32; "$T17/newbo" 64 0 2>&1 | grep -v 'shader cache' | tail -3; pool
fi
cat <<'TXT'
== optional, sudo, runtime (no reboot):
  sudo memory_pressure -S -l warn      # simulated warn (kern.memorypressure_manual_trigger); then: bash verify.sh  (section 1 shows holds 0)
  sudo sysctl debug.xegfx_shmem_pool_policy=0   # core17's rule (pool stays ~126 MB on the desktop); =1 back to core18
  sudo sysctl debug.xegfx_shmem_pool=0          # no pool (core16c allocation)
TXT
