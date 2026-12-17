#!/bin/zsh
# sudo zsh rollback.sh     -> removes the low-battery shutdown guard
[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
/bin/launchctl bootout system/local.hackintosh.lowbatt-guard 2>/dev/null
/bin/rm -f /Library/LaunchDaemons/local.hackintosh.lowbatt-guard.plist /usr/local/libexec/lowbatt-guard.sh
echo "removed (log /var/log/lowbatt-guard.log and /etc/lowbatt-guard.* left in place)"
