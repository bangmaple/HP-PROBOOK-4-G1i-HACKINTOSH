#!/bin/zsh
# Read-only sleep probe: battery charge + render-GT RC6 counter (MMIO 0x138108, 1.28 us units, 32-bit)
# from XeGfxAccel's sensor status, plus S0ixStandby's last-halt package residency.
# Usage: rc6-sleep-probe.sh before   (right before closing the lid, on battery)
#        rc6-sleep-probe.sh after    (within 10 min of wake; keep the sleep under 90 min: counter wraps at 5497 s)
# No sudo, no writes outside ./results, no debug.arlhwp.
set -u
D=${0:A:h}/results; mkdir -p "$D"
now=$(date +%s)
st=$(sysctl -n debug.xegfxaccel_gpu_sensors_status 2>/dev/null)
rc6=$(print -r -- "$st" | sed -nE 's/.*\(rc6 0x([0-9a-f]+) .*/\1/p')
cap=$(ioreg -rn AppleSmartBattery -w0 | sed -nE 's/.*"AppleRawCurrentCapacity" = ([0-9]+).*/\1/p')
mv=$(ioreg -rn AppleSmartBattery -w0 | sed -nE 's/.*"Voltage" = ([0-9]+).*/\1/p')
ext=$(ioreg -rn AppleSmartBattery -w0 | sed -nE 's/.*"ExternalConnected" = ([A-Za-z]+).*/\1/p')
case "${1:-}" in
before)
  print "t=$now rc6=$rc6 cap=$cap mv=$mv ext=$ext" > "$D/before.txt"; cat "$D/before.txt";;
after)
  [ -f "$D/before.txt" ] || { echo "run 'before' first"; exit 1; }
  eval $(sed 's/ /;/g' "$D/before.txt" | sed 's/\([a-z0-9]*\)=/b_\1=/g')
  dt=$(( now - b_t ))
  out="$D/$(date +%Y%m%d-%H%M%S)-after.txt"
  {
    print "sleep window ${dt} s, external power before=$b_ext after=$ext"
    if [ -n "$rc6" ] && [ -n "$b_rc6" ]; then
      d=$(( (16#$rc6 - 16#$b_rc6) & 0xffffffff ))
      print "render GT RC6: +$(( d * 128 / 100000 )) ms of ${dt}000 ms = $(( d * 128 / ((dt>0?dt:1) * 1000000) )) %  (wraps after 5497 s: ignore if window > 5400 s)"
    else print "render GT RC6: no reading (XeGfxAccel status missing)"; fi
    dm=$(( b_cap - cap )); [ $dt -gt 0 ] && print "battery: $b_cap -> $cap mAh, $dm mAh, ~$(( dm * 3600 / dt )) mA, ~$(( dm * 3600 / dt * (mv + b_mv) / 2 / 1000 )) mW"
    print -r -- "-- S0ixStandby last sleep"
    ioreg -r -c S0ixStandby -d1 -w0 | grep -E '"(Last halt C-state percent|Last C-state percent|Last 0xE2 at sleep|Sleep count)"'
    print -r -- "-- pmset (last 20 sleep/wake lines)"
    pmset -g log | grep -E "Sleep  |Wake  |DarkWake  " | tail -20 | cut -c1-170
  } | tee "$out";;
*) echo "usage: $0 before|after"; exit 2;;
esac
