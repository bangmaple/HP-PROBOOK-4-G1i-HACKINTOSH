#!/bin/bash
set -e
B="${1:-$(cd "$(dirname "$0")" && pwd)/build}"
DDIR="/Library/Application Support/ArlDmic"
DST="$DDIR/arldmicd"
PLIST="/Library/LaunchDaemons/com.thinkbook.arldmicd.plist"
DRV="/Library/Audio/Plug-Ins/HAL/ArlDmic.driver"

launchctl bootout system/com.thinkbook.arldmicd 2>/dev/null || true
if [ "$1" = "uninstall" ]; then
    rm -rf "$DRV" "$PLIST" "$DST"
    killall coreaudiod 2>/dev/null || true
    echo "ArlDmic userspace uninstalled."
    exit 0
fi

mkdir -p "$DDIR"
cp "$B/arldmicd" "$DST"
chown -R root:wheel "$DDIR"
chmod 755 "$DST"

cat > "$PLIST" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.thinkbook.arldmicd</string>
<key>ProgramArguments</key><array><string>$DST</string></array>
<key>MachServices</key><dict><key>com.thinkbook.arldmicd</key><true/></dict>
<key>RunAtLoad</key><true/><key>KeepAlive</key><true/>
</dict></plist>
PL
chown root:wheel "$PLIST"
chmod 644 "$PLIST"

mkdir -p "$(dirname "$DRV")"
rm -rf "$DRV"
cp -R "$B/ArlDmic.driver" "$DRV"
chown -R root:wheel "$DRV"
chmod -R go-w "$DRV"

launchctl bootstrap system "$PLIST"
killall coreaudiod 2>/dev/null || true
echo "ArlDmic userspace installed and coreaudiod restarted."
