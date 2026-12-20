#!/bin/bash
# verify.sh: no sudo.  After the reboot into core16.
#   bash verify.sh          status, per-page cost quiet and with free RAM fragmented, graphics regression
# Before (core15 ac64dc48, contiguous 16-page runs + memset, same machine, measurements/agebench-core15-live.txt,
# uptime ~4 h): iokit 1610-1735 ns/page quiet, 2009-2056 with tools/fragment 3072 MB; zero 241-245 ns/page;
# newbo 64 MB 41.8-45.1 ms quiet, 48.5-49.5 ms fragmented.  Right after boot: iokit 1012, newbo 64 MB 31.7 ms.
# Expected after (NOT proven, needs core16 loaded): zero ~0, iokit near the page-granular proxy (tools/wireproxy:
# 278-325 ns/page, the same with and without the fragmenter) plus IOKit's per-allocation overhead, and no growth in
# the fragmented phase; setup grows with "pages per physical piece" (worst case 1.0).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"; T="$HERE/tools"
bash "$HERE/install-core16.sh" status
case "$(sysctl -n debug.xegfx_build 2>/dev/null)" in core16*) ;; *) echo "core16 is not loaded: stop"; exit 1 ;; esac
echo "== 1. fresh-page cost, quiet vs fragmented (2 rounds)"
bash "$T/agebench.sh" 3072 2 2>&1 | grep -v 'shader cache'
echo "== 2. page-granular proxy (user space, for comparison)"
"$T/wireproxy" 64 5000
echo "== 3. regression: rendering with fresh buffers"
for t in rtest drawbench; do
  if [ -x "$HERE/../gpu-kernel-core15-20261219/tools/$t" ]; then
    echo "-- $t"; "$HERE/../gpu-kernel-core15-20261219/tools/$t" 2>&1 | grep -v 'shader cache' | tail -12
  fi
done
cat <<'EOF'
== optional A/B (sudo, runtime, no reboot; put the defaults back afterwards: contig 0, run 64, memset 0):
  sudo sysctl debug.xegfx_shmem_contig=1 debug.xegfx_shmem_run=16 debug.xegfx_shmem_memset=1 ; bash tools/agebench.sh
      # core15 allocation in the core16 binary: iokit should go back to ~1600-2000 ns/page and grow when fragmented
  sudo sysctl debug.xegfx_shmem_contig=0 debug.xegfx_shmem_run=64 debug.xegfx_shmem_memset=0
  sudo sysctl debug.xegfx_shmem_zcheck=1 ; tools/newbo 0 0 ; sysctl debug.xegfx_shmem_t ; sudo sysctl debug.xegfx_shmem_zcheck=0
      # must stay "0 not already zero" with page-granular allocations too (KMA_ZERO contract, now on that path)
EOF
