#!/bin/bash
# Brightness for HP ProBook 4 G1i (Arc 140T, XeGfx): patched XeNative (doReg[4] -> BLC_PWM_DUTY1),
# xebright CLI, and the xebrightkeys LaunchAgent (brightness keys / F14-F15).
#   sudo bash install-brightness.sh            install
#   sudo bash install-brightness.sh --remove   restore the original XeNative and remove the tools
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"; SRC="$HERE/hp-bl"
LE=/Library/Extensions/XeNative.kext; ORIG=/var/db/hp-xegfx-orig/XeNative.kext
AGENT=/Library/LaunchAgents/org.hp.xebrightkeys.plist
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
USER_UID=$(stat -f %u /dev/console)
if [ "${1:-}" = "--remove" ]; then
  launchctl bootout gui/$USER_UID "$AGENT" 2>/dev/null || true
  rm -f "$AGENT" /usr/local/bin/xebright /usr/local/bin/xebrightkeys
  if [ -d "$ORIG" ]; then rm -rf "$LE"; ditto --noextattr "$ORIG" "$LE"; chown -R root:wheel "$LE"; rebuild_aux; fi
  echo "Removed. Reboot."; exit 0
fi
if [ ! -d "$ORIG" ]; then mkdir -p "$(dirname "$ORIG")"; ditto --noextattr "$LE" "$ORIG"; echo "saved original -> $ORIG"; fi
rm -rf "$LE"; ditto --noextattr "$SRC/XeNative.kext" "$LE"
chown -R root:wheel "$LE"; chmod -R 755 "$LE"; codesign -f -s - "$LE"; codesign --verify --strict "$LE" && echo "codesign OK"
rebuild_aux
mkdir -p /usr/local/bin /var/db/xegfx
install -o root -g wheel -m 755 "$SRC/xebright" /usr/local/bin/xebright
install -o root -g wheel -m 755 "$SRC/xebrightkeys" /usr/local/bin/xebrightkeys
touch /var/db/xegfx/brightness; chmod 666 /var/db/xegfx/brightness; chmod 755 /var/db/xegfx
cat > "$AGENT" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.xebrightkeys</string>
  <key>ProgramArguments</key><array><string>/usr/local/bin/xebrightkeys</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ThrottleInterval</key><integer>10</integer>
</dict></plist>
PL
chown root:wheel "$AGENT"; chmod 644 "$AGENT"; plutil -lint "$AGENT"
echo "Done. Reboot (XeGfx entry), then grant Accessibility to /usr/local/bin/xebrightkeys:"
echo "  System Settings > Privacy & Security > Accessibility > + > Cmd+Shift+G > /usr/local/bin/xebrightkeys"
