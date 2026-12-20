#!/bin/bash
# agebench.sh [MB] [ROUNDS]: IOKit cost per fresh shmem page, on a quiet machine and with free RAM fragmented.
# No sudo.  Each phase: debug.xegfx_shmem_t before/after `newbo 64 0` (fresh 64 MB private buffer per submit, x20),
# the difference = this phase only.  Fragmented phase: tools/fragment MB (touch MB, free every other page) runs
# meanwhile.  Works on core15 (contiguous runs) and core16 (page-granular; also prints pieces per allocation).
set -u
H="$(cd "$(dirname "$0")" && pwd)"; MB=${1:-3072}; R=${2:-2}
[ -x "$H/fragment" ] || clang -O2 -o "$H/fragment" "$H/fragment.c" || exit 1
snap() { sysctl -n debug.xegfx_shmem_t | awk '
  /^runs /   { gsub(/[(),]/," "); for (i=1;i<=NF;i++) { if ($i=="runs") r=$(i+1); if ($i=="pages") p=$(i-1);
               if ($i=="iokit") io=$(i+1); if ($i=="setup") se=$(i+1); if ($i=="zero") ze=$(i+1); if ($i=="insert") in_=$(i+1) } }
  /^core16:/ { for (i=1;i<=NF;i++) if ($i=="physical") pc=$(i-1) }
  END { printf "%s %s %s %s %s %s %s\n", r, p, io, se, ze, in_, (pc==""?0:pc) }'; }
phase() {
  local a b; a=$(snap); "$H/newbo" 64 0 | sed 's/^/  /'; b=$(snap)
  echo "$a $b" | awk -v name="$1" '{ dr=$8-$1; dp=$9-$2; if (dp<=0) { print "  " name ": no new runs"; exit }
    printf "  %s: %d allocations, %d pages: iokit %d ns/page, setup %d, zero %d, insert %d", name, dr, dp,
      ($10-$3)*1000/dp, ($11-$4)*1000/dp, ($12-$5)*1000/dp, ($13-$6)*1000/dp;
    if ($14>$7) printf ", %.2f pages per physical piece", dp/($14-$7); printf "\n" }'
}
echo "build: $(sysctl -n debug.xegfx_build)  run=$(sysctl -n debug.xegfx_shmem_run) contig=$(sysctl -n debug.xegfx_shmem_contig 2>/dev/null || echo -) memset=$(sysctl -n debug.xegfx_shmem_memset 2>/dev/null || echo -)  uptime:$(uptime | sed 's/.*up//; s/,.*//')"
for i in $(seq "$R"); do
  phase "quiet      #$i"
  T=$(mktemp); "$H/fragment" "$MB" 25 > "$T" & F=$!
  for _ in $(seq 100); do [ -s "$T" ] && break; sleep 0.3; done; sed 's/^/  /' "$T"
  phase "fragmented #$i"
  kill $F 2>/dev/null; wait $F 2>/dev/null; rm -f "$T"
done
