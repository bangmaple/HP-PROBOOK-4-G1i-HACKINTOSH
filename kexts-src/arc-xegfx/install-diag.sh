#!/bin/bash
# sudo bash install-diag.sh          install the one-shot XeGfx display diagnostics daemon (runs at every boot,
#                                    does nothing unless XeGfxAccel is loaded)
# sudo bash install-diag.sh --remove remove it
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
P=/Library/LaunchDaemons/org.hp.xegfx-diag.plist
if [ "${1:-}" = "--remove" ]; then
  launchctl bootout system "$P" 2>/dev/null || true
  rm -f "$P" /usr/local/bin/xegfx-diag.sh; echo "removed"; exit 0
fi
install -m 755 -o root -g wheel "$HERE/xegfx-diag.sh" /usr/local/bin/xegfx-diag.sh
cat > "$P" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.xegfx-diag</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>/usr/local/bin/xegfx-diag.sh</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
EOF
chown root:wheel "$P"; chmod 644 "$P"
plutil -lint "$P"
echo "installed: runs once per XeGfx boot, results in /var/db/xegfx/diag-*/"
