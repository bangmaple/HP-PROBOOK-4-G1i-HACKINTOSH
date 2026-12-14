#!/usr/bin/env bash
7z l /mnt/c/Users/Administrator/hackintosh/usb/com.apple.recovery.boot/BaseSystem.dmg > /tmp/bs.txt 2>&1
awk '{ $1=$2=$3=$4=""; if (NF>5) {$5=""}; sub(/^ +/,""); print }' /tmp/bs.txt | sed 's/^[0-9]* *//' > /tmp/bsn.txt
P='macOS Base System'
echo "== top-level dirs/links"; grep -E "^$P/[^/]+$" /tmp/bsn.txt | sed "s#^$P##" | tr '\n' ' '; echo
echo "== private"; grep -E "^$P/private/[^/]+$" /tmp/bsn.txt | sed "s#^$P##" | tr '\n' ' '; echo
echo "== tools"; for f in usr/bin/log usr/bin/nohup bin/sleep sbin/dmesg sbin/mount_msdos sbin/mount usr/sbin/diskutil usr/sbin/ioreg bin/sh bin/sync usr/bin/hdiutil sbin/newfs_hfs sbin/newfs_msdos usr/sbin/sysctl usr/bin/kmutil usr/sbin/kextstat; do grep -qx "$P/$f" /tmp/bsn.txt && echo "  yes $f" || echo "  NO  $f"; done
echo "== rc scripts"; grep -E "^$P/(private/)?etc/rc" /tmp/bsn.txt | sed "s#^$P##"
echo "== launchd ramdisk/rc daemons"; grep -iE "^$P/System/Library/LaunchDaemons/.*(rc|ramdisk|Recovery|diskarb)" /tmp/bsn.txt | sed "s#^$P##" | head -12
