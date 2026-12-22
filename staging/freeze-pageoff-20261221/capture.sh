#!/bin/bash
# Freeze capture (read-only diagnosis). Run: sudo bash capture.sh
# Re-enables xesnap earlymark for ~10 s so the 1 s WindowServer stalls happen, samples WindowServer's
# threads during them (one process, not a system-wide stackshot), then disables earlymark again.
# Expect the screen to freeze for ~1-3 s a few times while it runs.
set -u
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
OUT=/tmp/freeze-sample; mkdir -p "$OUT"; chmod 755 "$OUT"
KILL=/private/tmp/xemtl-earlymark-off
restore() { touch "$KILL"; chmod 644 "$KILL"; echo "earlymark disabled again ($KILL)"; }
trap restore EXIT INT TERM
WS=$(pgrep -x WindowServer | head -1); [ -n "$WS" ] || { echo "no WindowServer"; exit 1; }
START=$(date '+%Y-%m-%d %H:%M:%S')
rm -f "$KILL"; echo "earlymark ON; sampling WindowServer pid $WS for 10 s - move a window or scroll during this"
sleep 1
sample "$WS" 10 1 -mayDie -fullPaths -file "$OUT/ws-sample.txt" >/dev/null 2>&1
restore; trap - EXIT
log show --start "$START" --predicate 'sender CONTAINS "NVRM" OR sender CONTAINS "xegfx" OR eventMessage CONTAINS "page-off"' --style compact 2>/dev/null | grep -E 'page-off|iop:' | tail -60 > "$OUT/kernel.txt"
tail -200 /tmp/xemtl.log | grep -E 'ws late' > "$OUT/wslate.txt"
chmod -R a+r "$OUT"
echo "done: $(wc -l < "$OUT/ws-sample.txt") sample lines, $(grep -c 'done in' "$OUT/kernel.txt") page-off lines, $(wc -l < "$OUT/wslate.txt") ws-late lines -> $OUT"
