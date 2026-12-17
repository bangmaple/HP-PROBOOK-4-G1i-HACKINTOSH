#!/bin/zsh
# lowbatt-guard: clean shutdown on low battery, because this hackintosh has no hibernate/standby
# safety net (hibernatemode 0, standby 0, Deep Idle only). Run by launchd every 60 s and on every
# wake (launchd runs a StartInterval job that was due during sleep at the next wake, including dark wakes).
#
# Policy (on battery only):
#   lid closed and charge <= LID_PCT   -> shutdown   (overnight sleep drain case)
#   any lid state and charge <= ANY_PCT -> shutdown  (last resort; macOS itself never does this here)
# Override thresholds in /etc/lowbatt-guard.conf (LID_PCT=.. ANY_PCT=..). Touch /etc/lowbatt-guard.off to disable.
LID_PCT=8
ANY_PCT=2
LOG=/var/log/lowbatt-guard.log
[[ -r /etc/lowbatt-guard.conf ]] && source /etc/lowbatt-guard.conf
[[ -e /etc/lowbatt-guard.off ]] && exit 0

batt=$(/usr/bin/pmset -g batt 2>/dev/null)
[[ "$batt" == *"'Battery Power'"* ]] || exit 0
pct=$(print -r -- "$batt" | /usr/bin/sed -nE 's/.*[[:space:]]([0-9]+)%;.*/\1/p' | /usr/bin/head -1)
[[ "$pct" == <-> ]] || exit 0
# The HP EC sometimes reports a bogus 100% at the very end (seen 12-16 12:42); a 100% reading on battery
# never triggers anything, so it is harmless here.
lid=$(/usr/sbin/ioreg -r -k AppleClamshellState -d1 2>/dev/null | /usr/bin/sed -nE 's/.*"AppleClamshellState" = (Yes|No).*/\1/p' | /usr/bin/head -1)

why=""
if [[ "$lid" == "Yes" && $pct -le $LID_PCT ]]; then why="lid closed, battery ${pct}% <= ${LID_PCT}%"
elif [[ $pct -le $ANY_PCT ]]; then why="battery ${pct}% <= ${ANY_PCT}%"
fi
[[ -n "$why" ]] || exit 0

print -r -- "$(/bin/date '+%F %T') shutdown: $why" >> "$LOG"
/usr/bin/logger -t lowbatt-guard "shutdown: $why"
/sbin/shutdown -h now "lowbatt-guard: $why"
