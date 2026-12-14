#!/bin/bash
# Switch the AC/battery power profile.  sudo hp-power-profile balanced|performance|saver|status
#   balanced    (default) battery: Low Power Mode off (full turbo), CPU EPP 0x80 (balanced) if ThinkBookHWPFix
#               1.1.2-hp is loaded, GT floor 1000 MHz + burst boost to 1800 after 3 ms late frames, no dim on unplug.
#   performance battery behaves exactly like AC (GT floor 1800, XCPM/CPUFriend EPP 0x30, no LPM).
#   saver       GT floor 800, CPU EPP 0xC0, dim on unplug (Low Power Mode stays OFF - user choice).
#   AC is the same in all profiles: EPP -1 (XCPM/CPUFriend 0x30), GT floor 1800.
F=/var/db/xegfx/power-profile
case "${1:-status}" in
  balanced|performance|saver)
    [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
    echo "$1" > "$F"; chmod 644 "$F"
    P=$(cat /var/run/hp-power-switch.pid 2>/dev/null)
    if [ -n "$P" ] && kill -HUP "$P" 2>/dev/null; then sleep 3; else echo "daemon not running; profile applies at next start"; fi
    cat /var/run/hp-power-switch.state 2>/dev/null;;
  status) cat /var/run/hp-power-switch.state 2>/dev/null || echo "no state (daemon not running?)";;
  *) echo "usage: $0 balanced|performance|saver|status" >&2; exit 2;;
esac
