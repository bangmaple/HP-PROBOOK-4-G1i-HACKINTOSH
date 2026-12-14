#!/bin/bash
# sudo bash sleep-mode.sh on|off|status -- S0ix (Deep Idle) sleep on "OpenCore XeGfx (HP)" boots.
#   on : flag + pmset for Deep Idle (no hibernation/standby/powernap); the tune daemon enables sleep on XeGfx boots
#   off: back to "no sleep" (display sleep only)
set -euo pipefail
case "${1:-status}" in
  on)
    sudo mkdir -p /var/db/xegfx; sudo touch /var/db/xegfx/sleep-enabled
    sudo pmset -a hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 womp 0 proximitywake 0 ttyskeepawake 0
    sudo pmset -a sleep 0 lidwake 1          # no idle system sleep yet: Apple menu > Sleep, the lid or power button
    sudo rm -f /var/vm/sleepimage
    if ioreg -l -w0 | grep -qE '"XeGfxPM" = "(attached|resumed)'; then sudo pmset -a disablesleep 0; echo "on (sleep allowed now)";
    else echo "on (takes effect on the next 'OpenCore XeGfx (HP)' boot)"; fi ;;
  off) sudo rm -f /var/db/xegfx/sleep-enabled; sudo pmset -a disablesleep 1; echo "off" ;;
  status)
    echo "flag: $([ -f /var/db/xegfx/sleep-enabled ] && echo on || echo off)"
    pmset -g | grep -E 'SleepDisabled|hibernatemode|standby |sleep ' | sed 's/^/  /'
    ioreg -rd1 -c IOPMrootDomain -w0 | grep -oE '"IOPMDeepIdleSupported" = [A-Za-z]+'
    ioreg -l -w0 | grep -oE '"XeGfxPM" = "[^"]*"' | head -1
    kextstat 2>/dev/null | grep -oE 'com.labrouss.S0ixStandby \([^)]*\)' || echo "S0ixStandby not loaded"
    pmset -g log | grep -E 'Entering Sleep|Wake from|DarkWake from' | tail -6 ;;
  *) echo "usage: $0 on|off|status"; exit 2 ;;
esac
