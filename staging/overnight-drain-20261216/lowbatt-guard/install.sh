#!/bin/zsh
# sudo zsh install.sh      -> installs the low-battery shutdown guard (LaunchDaemon), no reboot needed
set -e
[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
D=${0:A:h}
/usr/bin/plutil -lint "$D/local.hackintosh.lowbatt-guard.plist"
/bin/zsh -n "$D/lowbatt-guard.sh"
/bin/mkdir -p /usr/local/libexec
/usr/bin/install -m 0755 -o root -g wheel "$D/lowbatt-guard.sh" /usr/local/libexec/lowbatt-guard.sh
/usr/bin/install -m 0644 -o root -g wheel "$D/local.hackintosh.lowbatt-guard.plist" /Library/LaunchDaemons/local.hackintosh.lowbatt-guard.plist
/bin/launchctl bootout system/local.hackintosh.lowbatt-guard 2>/dev/null || true
/bin/launchctl bootstrap system /Library/LaunchDaemons/local.hackintosh.lowbatt-guard.plist
/bin/launchctl print system/local.hackintosh.lowbatt-guard | /usr/bin/grep -E 'state|run interval|last exit' || true
echo "installed. Log: /var/log/lowbatt-guard.log. Disable without uninstalling: sudo touch /etc/lowbatt-guard.off"
