#!/bin/zsh
# verify.sh - read-only state check for hp-fnkeys (agent, permissions, SSDT effect hint, last actions).
HERE="${0:A:h}"; BIN="$HOME/Library/Application Support/hpfnkeys/hpfnkeysd"
print "== agent"
launchctl print gui/$(id -u)/org.hp.hpfnkeys 2>/dev/null | grep -E "state =|pid =|last exit" || print "agent not loaded"
[ -x "$BIN" ] && print "installed sha256: $(shasum -a 256 "$BIN" | cut -c1-16)" || print "binary not installed"
print "== status (Bluetooth skipped)"
if [ -x "$BIN" ]; then "$BIN" --status --nobt; else "$HERE/bin/hpfnkeysd" --status --nobt; fi
print "== SSDT-HPFNKEYS in EFI"
for P in OC OCXE; do
  /usr/bin/python3 -I -c "
import plistlib;p=plistlib.load(open('/Volumes/OCBOOT/EFI/$P/config.plist','rb'))
e=[a['Path'] for a in p['ACPI']['Add'] if a['Path'].startswith('SSDT-HPFNKEYS') and a['Enabled']]
print('$P:', ', '.join(e) or 'no SSDT-HPFNKEYS entry')" 2>/dev/null
done
print "   (proof it is live: zsh capture.sh -> mic key must log 'sending key e001=5a' instead of 'e001=80'; or: bin/hpfnkeysd --keywatch shows 'key code 90' for the mic key)"
print "== last agent log lines"
tail -15 "$HOME/Library/Logs/hpfnkeysd.log" 2>/dev/null
