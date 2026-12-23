#!/bin/bash
# Light A/B checks for XeGfx 0.0.61. Near-zero GPU load. Restores every value on exit.
#   sudo bash ab-test.sh fast    each fix of debug.xegfx_fast on/off: submit latency and execbuffer time
#   sudo bash ab-test.sh floor   GT minimum clock 800/1200/1800/2250: act MHz and the PL4/EDP limit bit
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
g() { sysctl -n "$1" 2>/dev/null; }
case "${1:-}" in
fast)
  OLD=$(g debug.xegfx_fast); [ -n "$OLD" ] || { echo "debug.xegfx_fast is missing: XeGfx 0.0.61 is not running" >&2; exit 1; }
  trap 'sysctl debug.xegfx_fast="$OLD" >/dev/null; echo "restored debug.xegfx_fast=$(g debug.xegfx_fast)"' EXIT
  for v in 0 1 0 7 0 7; do
    sysctl debug.xegfx_fast=$v >/dev/null; echo "===== debug.xegfx_fast=$(g debug.xegfx_fast)"
    "$HERE/eblat" 40 render
    echo "-- counters before 20 s of normal desktop use"; g debug.xegfx_eb; g debug.xegfx_shmem_t; g debug.xegfx_fast_stats
    sleep 20
    echo "-- counters after"; g debug.xegfx_eb; g debug.xegfx_shmem_t; g debug.xegfx_fast_stats
  done ;;
floor)
  OLD=$(g debug.xegfx_gt_min); case "$OLD" in ''|*[!0-9]*) echo "cannot read debug.xegfx_gt_min" >&2; exit 1;; esac
  trap 'sysctl debug.xegfx_gt_min="$OLD" >/dev/null; echo "restored debug.xegfx_gt_min=$(g debug.xegfx_gt_min)"' EXIT
  for f in 2250 1800 1200 800 2250; do
    sysctl debug.xegfx_gt_min=$f >/dev/null; sleep 1; echo "===== floor $f (use the desktop as usual)"
    for i in $(seq 1 15); do
      printf 'min %s act %s | %s\n' "$(g debug.xegfx_gt_min)" "$(g debug.xegfx_gt_act)" "$(g debug.hphwp.edp | grep -o 'GT0_PERF_LIMIT[^ ]*' | head -1)"
      sleep 1
    done
  done ;;
*) sed -n 2,4p "$0"; exit 2 ;;
esac
