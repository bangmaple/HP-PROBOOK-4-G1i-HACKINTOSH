#!/bin/bash
# verify.sh: no sudo.  After the reboot into core17.
#   bash verify.sh          status, where a fresh page's time goes (quiet / fragmented), graphics regression
# Before (core16c 0561531a, same machine, measurements/agebench-core16c-live.txt, uptime 24 min): newbo 64 MB
# 22.3-31.2 ms; get_pages 1126-1659 ns/page = IOKit path (iokit 680-858 + setup 102-365) + outside grab 298-386.
# Expected after (NOT proven, needs core17 loaded): most newbo pages from the pool path (take + zero + insert,
# ~250 ns/page) instead of the IOKit path (~800-1200); get_pages ~550-700 ns/page; newbo 64 MB ~12-18 ms.
# "core17 thread shadows": lookups over 8 probes should stay at or near 0.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; T="$HERE/tools"
bash "$HERE/install-core17.sh" status
case "$(sysctl -n debug.xegfx_build 2>/dev/null)" in core17*) ;; *) echo "core17 is not loaded: stop"; exit 1 ;; esac
echo "== 1. fresh-page cost by path, quiet vs fragmented (2 rounds)"
bash "$T/agebench.sh" 3072 2 2>&1 | grep -v 'shader cache'
echo "== 2. newbo, all sizes"
"$T/newbo" 0 0 2>&1 | grep -v 'shader cache'
echo "== 3. regression: rendering with fresh (now often recycled) buffers"
for t in rtest drawbench; do
  if [ -x "$HERE/../gpu-kernel-core15-20261219/tools/$t" ]; then
    echo "-- $t"; "$HERE/../gpu-kernel-core15-20261219/tools/$t" 2>&1 | grep -v 'shader cache' | tail -12
  fi
done
echo "== 4. pool drains when idle (expect 'holds 0 pages' and drains > 0 after 2 s)"
sleep 2; sysctl -n debug.xegfx_shmem_t | grep -E '^core17'
cat <<'TXT'
== optional A/B in the same boot (sudo, runtime, no reboot; default afterwards: pool 128):
  sudo sysctl debug.xegfx_shmem_pool=0 ; sleep 2 ; bash tools/agebench.sh 3072 1   # core16c allocation
  sudo sysctl debug.xegfx_shmem_pool=128 ; bash tools/agebench.sh 3072 1
  sudo sysctl debug.xegfx_shmem_run=512   ; bash tools/agebench.sh 3072 1   # bigger IOKit allocations on pool misses
  sudo sysctl debug.xegfx_shmem_run=64
TXT
