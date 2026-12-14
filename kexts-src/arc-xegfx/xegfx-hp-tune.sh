#!/bin/bash
# Boot-time XeGfx/XeMTL tuning for HP ProBook 4 G1i (Arc 140T), mirroring Honor's daily setup.
# /private/tmp is wiped every boot, so the plugin switch files must be re-created each boot.
#  - xemtl-ws-nowait     : Honor A-79 "iron rule" - WindowServer hands the frame over without
#                          waiting for GPU completion (without it every composite serialises).
#  - xemtl-sync-app-surf : non-WindowServer IOSurface commits wait for GPU completion
#                          (kernel lacks implicit fences 0021/0022) - avoids stale app frames.
#  - spvcache 1777       : let WindowServer/apps persist compiled SPIR-V (Honor final: 1777,
#                          2,566 shaders, 0 misses; 0755 means every boot recompiles Liquid Glass).
#  - boost 2000 MHz      : Honor xegfx-dynboost - burst clock for frames > boost_us.
# Power-aware clock floor (Honor xegfx-gpufloor.sh: "compositor burst is gated on GPU completion,
# latch->sig ~25 ms at the 800 MHz default; a higher floor shortens the burst").
#   AC:      gt_min 1800, boost after 1.5 ms frames, hold 300 ms  -> animations start at speed
#   battery: gt_min 800 (stock), boost after 3 ms, hold 150 ms    -> stock power use
# ponytail: polls pmset every 15 s; switch to IOPSNotificationCreateRunLoopSource if that ever matters.
set_profile() {
  sysctl -w debug.xegfx_gt_min="$1" debug.xegfxaccel_iop_xe_boost_us="$2" \
            debug.xegfxaccel_iop_xe_boost_hold_ms="$3" >/dev/null 2>&1
  echo "[$(ts)] power=$4 gt_min=$(sysctl -n debug.xegfx_gt_min) boost_us=$(sysctl -n debug.xegfxaccel_iop_xe_boost_us) hold_ms=$(sysctl -n debug.xegfxaccel_iop_xe_boost_hold_ms)" >> "$LOG"
}
power_loop() {
  # Re-assert every poll, not only on AC<->battery transitions: XeGfxAccel's burst boost saves the
  # current gt_min, raises it to boost_mhz and restores the SAVED value after hold_ms - a profile
  # write that lands mid-boost gets overwritten (seen: battery floor stuck at the AC 1800).
  local last="" want cur
  while :; do
    src=$(pmset -g ps | head -1)
    case "$src" in *"AC Power"*) now=ac; want=1800;; *) now=batt; want=800;; esac
    if [ "$now" != "$last" ]; then
      if [ "$now" = ac ]; then set_profile 1800 1500 300 ac; else set_profile 800 3000 150 battery; fi
      last=$now
    else
      cur=$(sysctl -n debug.xegfx_gt_min 2>/dev/null)
      boost=$(sysctl -n debug.xegfxaccel_iop_xe_boost_mhz 2>/dev/null)
      if [ -n "$cur" ] && [ "$cur" != "$want" ] && [ "$cur" != "$boost" ]; then
        sysctl -w debug.xegfx_gt_min="$want" >/dev/null 2>&1
        echo "[$(ts)] gt_min drifted $cur -> re-set $want ($now)" >> "$LOG"
      fi
    fi
    sleep 15
  done
}
LOG=/var/db/xegfx/hp-tune.log
mkdir -p /var/db/xegfx
ts(){ date '+%F %T'; }
for f in xemtl-ws-nowait xemtl-sync-app-surf; do
  : > "/private/tmp/$f"; chmod 644 "/private/tmp/$f"
done
chmod 1777 /Library/GPUBundles/xemtl/spvcache 2>/dev/null
echo "[$(ts)] flags: $(ls /private/tmp | grep -E '^xemtl-(ws-nowait|sync-app-surf)$' | tr '\n' ' ') spvcache=$(stat -f %Lp /Library/GPUBundles/xemtl/spvcache)" >> "$LOG"
# System sleep follows the boot entry: only an XeGfx boot (which has the GPU suspend/resume layer) may sleep, and
# only after `sleep-mode.sh on` created the flag. GOP/SAFE boots keep sleep disabled (nothing could resume the GPU).
sleep_policy() {
  if [ "$1" = xe ] && [ -f /var/db/xegfx/sleep-enabled ]; then pmset -a disablesleep 0; else pmset -a disablesleep 1; fi
  echo "[$(ts)] sleep policy ($1): $(pmset -g | awk '/SleepDisabled/{print "SleepDisabled="$2}')" >> "$LOG"
}
pmset -a disablesleep 1    # until XeGfx proves it is up
for i in $(seq 1 90); do
  if [ -n "$(sysctl -n debug.xegfxaccel_iop_xe_boost_mhz 2>/dev/null)" ]; then
    sleep_policy xe
    sysctl -w debug.xegfxaccel_iop_xe_boost_mhz=2000 >/dev/null 2>&1
    echo "[$(ts)] boost_mhz=$(sysctl -n debug.xegfxaccel_iop_xe_boost_mhz) gt=$(sysctl -n debug.xegfx_gt 2>/dev/null | head -1)" >> "$LOG"
    power_loop   # never returns
    exit 0
  fi
  sleep 1
done
echo "[$(ts)] XeGfxAccel not loaded (GOP boot?) - boost skipped" >> "$LOG"
sleep_policy gop
exit 0
