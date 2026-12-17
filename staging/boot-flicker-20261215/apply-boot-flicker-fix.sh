#!/bin/bash
# boot-flicker-20261215: stop OpenCore printing its debug log ON SCREEN over boot.efi's Apple logo / progress bar.
#   Misc/Debug/Target 67 (0x43 = enable | onscreen console | file) -> 65 (0x41 = enable | file).
#   The log file on OCBOOT (opencore-*.txt) and AppleDebug stay as they are; only the onscreen copy goes.
# Applies to EFI/OC and EFI/OCXE (kept identical); OCSAFE/OCGOP untouched.  Backs up first, validates after.
#   bash apply-boot-flicker-fix.sh            apply (no sudo needed: OCBOOT is user-writable)
#   bash apply-boot-flicker-fix.sh --rollback put the backed-up configs back
set -euo pipefail
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=$HOME/hackintosh/backups
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p "$BK"
for p in OC OCXE; do
  f=/Volumes/OCBOOT/EFI/$p/config.plist
  [ -f "$f" ] || { echo "skip $p (no config)"; continue; }
  if [ "${1:-}" = "--rollback" ]; then
    b=$(ls -t "$BK"/config-"$p"-bootflicker-*.plist 2>/dev/null | head -1)
    [ -n "$b" ] || { echo "no backup for $p" >&2; exit 1; }
    cp -p "$b" "$f"; echo "$p restored from $b"; continue
  fi
  cur=$(/usr/libexec/PlistBuddy -c 'Print :Misc:Debug:Target' "$f")
  [ "$cur" = 65 ] && { echo "$p already Target=65"; continue; }
  [ "$cur" = 67 ] || { echo "$p Target is $cur, not 67: not touching it" >&2; exit 1; }
  cp -p "$f" "$BK/config-$p-bootflicker-$TS.plist"
  python3 -I - "$f" <<'PY'
import plistlib, sys
p = sys.argv[1]
with open(p, 'rb') as fh: d = plistlib.load(fh)
d['Misc']['Debug']['Target'] = 65
with open(p, 'wb') as fh: plistlib.dump(d, fh, sort_keys=False)
PY
  "$OCV" "$f" | tail -2
  echo "$p: Target 67 -> 65 (backup $BK/config-$p-bootflicker-$TS.plist)"
done
echo "Reboot and watch the Apple logo progress bar."
