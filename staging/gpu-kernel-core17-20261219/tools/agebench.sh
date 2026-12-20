#!/bin/bash
# agebench.sh [MB] [ROUNDS]: where a fresh shmem page's time goes, quiet and with free RAM fragmented.  No sudo.
# Each phase: debug.xegfx_shmem_t before/after `newbo 64 0` (a fresh 64 MB private buffer per submit, x20); the
# difference is that phase only.  Prints per page: get_pages (all of it), outside grab (i915 loop, locks, sg, dma),
# the IOKit path (iokit + setup, allocations that went to IOKit) and, on core17, the pool path (take + zero + insert,
# allocations served from freed runs) with the share of pages each path served.  Works on core16c and core17.
set -u
H="$(cd "$(dirname "$0")" && pwd)"; MB=${1:-3072}; R=${2:-2}
[ -x "$H/fragment" ] || clang -O2 -o "$H/fragment" "$H/fragment.c" || exit 1
# fields: gp_pages gp_us grab_us run_pages iokit_us setup_us pool_pages take_us pzero_us pins_us
snap() { sysctl -n debug.xegfx_shmem_t | awk '
  /^get_pages/ { gp=$4; gt=$6 }
  /^grab/      { gr=$4 }
  /^runs /     { gsub(/[(),]/," "); for (i=1;i<=NF;i++) { if ($i=="pages" && rp=="") rp=$(i-1); if ($i=="iokit") io=$(i+1); if ($i=="setup") se=$(i+1) } }
  /^core17 pool/ { gsub(/[(),;]/," "); for (i=1;i<=NF;i++) { if ($i=="pages" && $(i-2)!="holds" && pp=="") pp=$(i-1);
                   if ($i=="take") tk=$(i+1); if ($i=="zero") pz=$(i+1); if ($i=="insert") pi=$(i+1) } }
  END { printf "%s %s %s %s %s %s %s %s %s %s\n", gp, gt, gr, rp, io, se, (pp==""?0:pp), (tk==""?0:tk), (pz==""?0:pz), (pi==""?0:pi) }'; }
phase() {
  local a b; a=$(snap); "$H/newbo" 64 0 2>&1 | grep -v 'shader cache' | sed 's/^/  /'; b=$(snap)
  echo "$a $b" | awk -v name="$1" '{ gp=$11-$1; if (gp<=0) { print "  " name ": no new pages"; exit }
    gt=$12-$2; gr=$13-$3; rp=$14-$4; io=$15-$5; se=$16-$6; pp=$17-$7; tk=$18-$8; pz=$19-$9; pi=$20-$10;
    printf "  %s: %d pages: get_pages %d ns/page, outside grab %d", name, gp, gt*1000/gp, (gt-gr)*1000/gp;
    if (rp>0) printf "; IOKit path %d%% of pages: iokit %d + setup %d ns/page", rp*100/(rp+pp), io*1000/rp, se*1000/rp;
    if (pp>0) printf "; pool path %d%%: take %d + zero %d + insert %d ns/page", pp*100/(rp+pp), tk*1000/pp, pz*1000/pp, pi*1000/pp;
    printf "\n" }'
}
echo "build: $(sysctl -n debug.xegfx_build)  run=$(sysctl -n debug.xegfx_shmem_run) contig=$(sysctl -n debug.xegfx_shmem_contig 2>/dev/null || echo -) memset=$(sysctl -n debug.xegfx_shmem_memset 2>/dev/null || echo -) pool=$(sysctl -n debug.xegfx_shmem_pool 2>/dev/null || echo -)  uptime:$(uptime | sed 's/.*up//; s/,.*//')"
echo "free pages: $(vm_stat | awk '/Pages free/ {gsub(/\./,"",$3); print $3}')"
for i in $(seq "$R"); do
  phase "quiet      #$i"
  T=$(mktemp); "$H/fragment" "$MB" 25 > "$T" & F=$!
  for _ in $(seq 100); do [ -s "$T" ] && break; sleep 0.3; done; sed 's/^/  /' "$T"
  phase "fragmented #$i"
  kill $F 2>/dev/null; wait $F 2>/dev/null; rm -f "$T"
done
sysctl -n debug.xegfx_shmem_t | grep -E '^core17' || true
