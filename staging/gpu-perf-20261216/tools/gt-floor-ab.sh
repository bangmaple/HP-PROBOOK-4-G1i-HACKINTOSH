#!/bin/bash
# gt-floor-ab.sh: measure what the GT minimum frequency (debug.xegfx_gt_min) buys, on AC, with the CPU also loaded.
#   sudo bash gt-floor-ab.sh [floors...]     default: 800 1200 1500 1800 2250
# For each floor: set it, settle 5 s, run gpubench fma + the combined video/scroll scenario with a second GPU-load
# process, sample GT act and package temperature every 0.5 s. Restores the floor it found at the end (also on Ctrl-C).
# Quit CoreMonitor first (its helper re-applies its own floor). Writes results next to this script.
set -u
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"; GB="$HERE/gpubench"; U="${SUDO_USER:-$USER}"
FLOORS="${*:-800 1200 1500 1800 2250}"
ORIG=$(sysctl -n debug.xegfx_gt_min) || { echo "no debug.xegfx_gt_min"; exit 1; }
trap 'sysctl -q debug.xegfx_gt_min=$ORIG; echo "floor restored to $ORIG"' EXIT
OUT="$HERE/../measurements/gt-floor-ab-$(date +%Y%m%d-%H%M%S).txt"; mkdir -p "$(dirname "$OUT")"
pkgtemp() { local h; h=$(sysctl -n debug.hphwp.status 2>/dev/null | grep -o 'PKG_THERM(1B1)=0x[0-9a-f]*' | head -1 | cut -d= -f2); [ -n "$h" ] && echo $((105 - ((h >> 16) & 127))) || echo -; }
{
echo "# GT floor A/B $(date), power: $(pmset -g batt | head -1)"; echo "# floor | GT act avg/min/max during combined | pkg temp start/end C | fma GFLOPS | combined line"
for f in $FLOORS; do
  sysctl -q debug.xegfx_gt_min=$f; sleep 5
  t0=$(pkgtemp)
  fma=$(sudo -u "$U" "$GB" micro 2>/dev/null | grep -o 'fma: [0-9]* GFLOPS' | head -1)
  sudo -u "$U" "$GB" load 12 10 >/dev/null 2>&1 &
  ( for i in $(seq 1 20); do sysctl -n debug.xegfx_gt | awk '{print $4}'; sleep 0.5; done ) > /tmp/gtab.$$ &
  sleep 1; c=$(sudo -u "$U" "$GB" combined 8 4 nv12 2>/dev/null | grep '^combined' | sed 's/combined nv12 video, 4 tiles\/frame, //'); wait
  a=$(awk '{s+=$1; if(min==""||$1<min)min=$1; if($1>max)max=$1} END{printf "%d/%d/%d", s/NR, min, max}' /tmp/gtab.$$)
  echo "$f | $a | $t0/$(pkgtemp) | $fma | $c"
done; rm -f /tmp/gtab.$$
} | tee "$OUT"
chown "$U" "$OUT" 2>/dev/null; echo "saved $OUT"
