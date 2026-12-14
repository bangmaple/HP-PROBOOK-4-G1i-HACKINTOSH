#!/bin/bash
# After every wake, record the display stack for 90 s into ~/hackintosh/logs/wake-<time>/ (survives a forced reboot).
#   nohup bash ~/hackintosh/usb/hp-ecwake/wake-watch.sh >/dev/null 2>&1 &
OUT=~/hackintosh/logs; IOG=/System/Library/Extensions/IOGraphicsFamily.kext/iogdiagnose
last=$(sysctl -n kern.waketime 2>/dev/null)
while :; do
  /bin/sleep 2
  now=$(sysctl -n kern.waketime 2>/dev/null)
  [ "$now" = "$last" ] && continue
  last=$now; d="$OUT/wake-$(date +%m%d-%H%M%S)"; mkdir -p "$d"
  for i in $(seq 0 5 90); do
    {
      echo "=== +${i}s $(date +%T)"
      ioreg -l -w0 | grep -oE '"XeGfxPM" = "[^"]*"'
      ioreg -rn HPECWake -w0 | grep -E '"(Last[A-Za-z]*|Cycles|Promotions|DarkStays)"'
      pmset -g assertions | grep -E 'UserIsActive|PreventSystemSleep|PreventUserIdle|Kernel Assertions|id=' | head -12
      ioreg -c IOHIDSystem -r -d1 -w0 | grep -o '"HIDIdleTime" = [0-9]*'
    } >> "$d/state.txt" 2>&1
    [ $((i % 15)) = 0 ] && $IOG > "$d/iog-$i.txt" 2>&1
    sync; /bin/sleep 5
  done
  pmset -g log | tail -40 > "$d/pmset-tail.txt"; sync
done
