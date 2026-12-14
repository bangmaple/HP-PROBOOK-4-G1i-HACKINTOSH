#!/bin/bash
# One-shot XeGfx display diagnostics (LaunchDaemon org.hp.xegfx-diag). Does nothing on GOP boots.
# On an XeGfx boot it saves dmesg + debug.xegfx_disp + accel counters to /var/db/xegfx/diag-<time>/, then walks
# through three live mitigations, announcing each with N chimes so the user can say which one fixed the picture:
#   1 chime : synchronous flips      (iop_xe_defer=0)
#   2 chimes: copy path, no zero-copy (iop_xe_flip=0)
#   3 chimes: pipe colour stages off  (iop_colour=0)
#   4 chimes: done (everything stays as set until reboot)
set -u
OUT=/var/db/xegfx/diag-$(date +%Y%m%d-%H%M%S)
SND=/System/Library/Sounds/Glass.aiff

kextstat 2>/dev/null | grep -q org.watchthelight.XeGfxAccel || exit 0
mkdir -p "$OUT"
exec >>"$OUT/run.log" 2>&1

ctl() {  # ctl name value: the accel registers debug.nvaccel_* (some builds rename to debug.xegfxaccel_*)
  sysctl -w "debug.nvaccel_$1=$2" 2>/dev/null || sysctl -w "debug.xegfxaccel_$1=$2" 2>/dev/null || echo "no sysctl $1"
}
snap() {
  local t="$1"
  echo "[$(date +%T)] snapshot $t"
  dmesg > "$OUT/$t-dmesg.txt" 2>&1
  sysctl -n debug.xegfx_disp > "$OUT/$t-disp.txt" 2>&1
  sysctl debug 2>/dev/null | grep -E '^debug\.(xegfx|nvaccel|xegfxaccel)' > "$OUT/$t-sysctl.txt"
  ioreg -l -w0 -c XeGfxFramebuffer > "$OUT/$t-ioreg-fb.txt" 2>&1
  system_profiler SPDisplaysDataType > "$OUT/$t-displays.txt" 2>&1
}
chime() { local i; for ((i = 0; i < $1; i++)); do afplay "$SND" 2>/dev/null; sleep 0.4; done; }

# wait for WindowServer to be up for ~25 s (login window or desktop)
for _ in $(seq 1 60); do pgrep -x WindowServer >/dev/null && break; sleep 2; done
sleep 25
snap 0-start

sleep 15; chime 1; ctl iop_xe_defer 0;  sleep 1; snap 1-defer0
sleep 20; chime 2; ctl iop_xe_flip 0;   sleep 1; snap 2-flip0
sleep 20; chime 3; ctl iop_colour 0;    sleep 1; snap 3-colour0
sleep 20; chime 4; snap 4-end
echo "[$(date +%T)] done"
