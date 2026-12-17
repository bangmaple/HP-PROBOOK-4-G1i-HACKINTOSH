#!/bin/zsh
# optional-disable-aaceld.sh on|off|status   -- SPECULATIVE fallback, try only if -btlfxa2dpcheck does not fix A2DP.
# bluetoothd (Tahoe 25G342) reads bool A2DP/DisableAACELD from the CFPreferences domain
# com.apple.MobileBluetooth.debug (found by disassembly: strings "A2DP" + "DisableAACELD", getBool() uses
# that domain). With it set, bluetoothd should pick MPEG-2,4 AAC (or SBC) instead of Apple AAC-ELD (0x80ff).
# bluetoothd runs as root, so the system-wide file in /Library/Preferences is used -> needs sudo (you run it).
# Takes effect when the AirPods reconnect (or after `sudo killall bluetoothd`, which BT restarts at once).
set -eu
F=/Library/Preferences/com.apple.MobileBluetooth.debug
case ${1:-status} in
  on)  sudo defaults write $F A2DP -dict-add DisableAACELD -bool true
       echo "set. Reconnect the AirPods (or: sudo killall bluetoothd)."
       echo "check: /usr/bin/log show --last 5m --predicate 'process == \"bluetoothd\"' | grep 'Selected preferred codec'";;
  off) sudo defaults delete $F A2DP 2>/dev/null || true
       # remove the file only if it is now empty (we created it)
       [[ "$(defaults read $F 2>/dev/null | tr -d ' \n')" == "{}" ]] && sudo rm -f $F.plist || true
       echo "removed. Reconnect the AirPods.";;
  status) defaults read $F 2>/dev/null || echo "not set (default: AAC-ELD allowed)";;
  *) echo "usage: $0 on|off|status"; exit 1;;
esac
