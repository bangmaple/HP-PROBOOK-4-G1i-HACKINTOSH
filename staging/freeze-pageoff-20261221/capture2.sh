#!/bin/bash
# Freeze capture 2 (read-only diagnosis). Run: sudo bash capture2.sh
# Capture 1 caught no freeze in 10 s. This one triggers the screenshot path on purpose: earlymark on, WindowServer sampled
# for 20 s (one process, no system-wide stackshot), 6 screenshots taken 2.5 s apart during it, earlymark off again at the end
# (also on Ctrl-C). Expect a few 1-3 s screen stalls and possibly a garbled frame while it runs.
set -u
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
U=${SUDO_USER:-$(stat -f %Su /dev/console)}
OUT=/tmp/freeze-sample2; rm -rf "$OUT"; mkdir -p "$OUT"; chmod 755 "$OUT"
KILL=/private/tmp/xemtl-earlymark-off
restore() { touch "$KILL"; chmod 666 "$KILL"; chown "$U" "$KILL" 2>/dev/null; echo "earlymark disabled again ($KILL)"; }
trap restore EXIT INT TERM
WS=$(pgrep -x WindowServer | head -1); [ -n "$WS" ] || { echo "no WindowServer"; exit 1; }
N0=$(grep -c 'ws late' /tmp/xemtl.log 2>/dev/null || echo 0)
sysctl -n debug.nvaccel_iop_xe_po 2>/dev/null | head -1 > "$OUT/po-before.txt"
rm -f "$KILL"; echo "earlymark ON; sampling WindowServer pid $WS for 20 s, 6 screenshots"
sleep 1.2
sample "$WS" 20 1 -mayDie -fullPaths -file "$OUT/ws-sample.txt" >/dev/null 2>&1 &
SP=$!
sleep 1.5
for i in 1 2 3 4 5 6; do
  t0=$(perl -MTime::HiRes=time -e 'print time')
  sudo -u "$U" screencapture -x "$OUT/shot$i.png"
  perl -MTime::HiRes=time -e "printf \"shot$i %.0f ms\n\",(time-$t0)*1000" | tee -a "$OUT/shots.txt"
  sleep 2.5
done
wait $SP
restore; trap - EXIT
sysctl -n debug.nvaccel_iop_xe_po 2>/dev/null | head -1 > "$OUT/po-after.txt"
grep 'ws late' /tmp/xemtl.log | tail -n +$((N0+1)) > "$OUT/wslate.txt"
grep -v 'ws late' /tmp/xemtl.log | tail -40 > "$OUT/xemtl-tail.txt"
chmod -R a+r "$OUT"
echo "done: $(wc -l < "$OUT/wslate.txt") new ws-late lines -> $OUT"
