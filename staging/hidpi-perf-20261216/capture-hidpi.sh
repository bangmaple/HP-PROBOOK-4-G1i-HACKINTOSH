#!/bin/bash
# capture-hidpi.sh: one HiDPI stutter capture. Run as: sudo bash capture-hidpi.sh
# Opens and closes Mission Control 3 times by itself (do not touch the trackpad for about 10 s) and records:
#   WindowServer and Dock stack samples, a system-wide spindump (who waits on what), the flip timeline with a cause
#   per slow frame, GT clock and limit reason, X11 counters, per-thread WindowServer CPU, top.
# Read-only: changes no setting, writes only capture-<time>/ next to this script. Only named sysctls are read.
set -u
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
U=${SUDO_USER:-$(stat -f %Su /dev/console)}
D="$HERE/capture-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$D"
WS=$(pgrep -x WindowServer); DOCK=$(pgrep -x Dock)
system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|Looks like' > "$D/display.txt"
ps -M -p "$WS" > "$D/ws-threads-before.txt"
echo "Capturing about 10 s: Mission Control opens and closes 3 times by itself."
(for i in $(seq 1 32); do echo "$(sysctl -n debug.xegfx_gt) | $(sysctl -n debug.xegfxaccel_gpu_sensors_status 2>/dev/null | grep -o 'util [0-9]* %\|package [0-9]* C\|now: [A-Z0-9 ]*logged' | tr '\n' ' ')"; sleep 0.25; done) > "$D/gt.txt" &
(top -l 8 -s 1 -o cpu -n 12 -stats pid,command,cpu,state > "$D/top.txt" 2>/dev/null) &
sample "$WS" 7 -file "$D/windowserver.sample.txt" >/dev/null 2>&1 &
[ -n "$DOCK" ] && { sample "$DOCK" 7 -file "$D/dock.sample.txt" >/dev/null 2>&1 & }
# no spindump: its system-wide stackshot NMIs every CPU; on this ARL box CPUs 0/14 missed the NMI -> mp_kdp_enter panic (12-16 22:09)
sleep 0.5
for i in 1 2 3; do sudo -u "$U" open -a "Mission Control"; sleep 1.2; sudo -u "$U" open -a "Mission Control"; sleep 1.2; done
wait
ps -M -p "$WS" > "$D/ws-threads-after.txt"
sysctl -n debug.nvaccel_iop_xe_tl > "$D/timeline.txt" 2>/dev/null
for k in xegfxaccel_x11 xegfxaccel_iop_xe_tile4_frames xegfxaccel_iop_xe_ccs_frames xegfxaccel_iop_xe_tile4_plane xegfxaccel_iop_xe_mark_max_us; do
  echo "$k: $(sysctl -n debug.$k 2>/dev/null)"; done > "$D/counters.txt"
python3 -I "$HERE/tools/tlclass.py" "$D/timeline.txt" > "$D/timeline-summary.txt" 2>&1
chown -R "$U" "$D"
cat "$D/display.txt" "$D/timeline-summary.txt"
echo "saved $D"
