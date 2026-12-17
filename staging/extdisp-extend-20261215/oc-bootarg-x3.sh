#!/bin/bash
# oc-bootarg-x3.sh: add/remove an X3 diagnostic boot-arg token in OpenCore (EFI/OC + EFI/OCXE, kept identical).
#   bash oc-bootarg-x3.sh add xegfxx3noaccel=1   software fallback: the external display gets no accelerator head/pipe,
#                                                WindowServer draws it unaccelerated into its aperture (pipe B's buffer)
#   bash oc-bootarg-x3.sh remove xegfxx3noaccel  drop that token again
#   bash oc-bootarg-x3.sh show
# Backs up each config to ~/hackintosh/backups/config-<OC|OCXE>-x3bootarg-<ts>.plist and runs ocvalidate.  No sudo:
# OCBOOT is user-writable.  boot-args is in NVRAM->Delete, so the change applies at the next boot.
set -euo pipefail
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate; BK=$HOME/hackintosh/backups; TS=$(date +%Y%m%d-%H%M%S)
G=7C436110-AB2A-4BBB-A880-FE41995C9F82
mkdir -p "$BK"
for p in OC OCXE; do
  f=/Volumes/OCBOOT/EFI/$p/config.plist; [ -f "$f" ] || continue
  case "${1:-show}" in
  show) echo "$p: $(/usr/libexec/PlistBuddy -c "Print :NVRAM:Add:$G:boot-args" "$f" | tr ' ' '\n' | grep -E '^xegfxx3' | tr '\n' ' ')"; continue ;;
  add|remove) [ -n "${2:-}" ] || { echo "token needed" >&2; exit 2; } ;;
  *) sed -n 2,7p "$0"; exit 2 ;;
  esac
  cp -p "$f" "$BK/config-$p-x3bootarg-$TS.plist"
  python3 -I - "$f" "$1" "$2" "$G" <<'PY'
import plistlib, sys
f, op, tok, g = sys.argv[1:5]
d = plistlib.load(open(f, 'rb'))
a = d['NVRAM']['Add'][g]['boot-args'].split()
key = tok.split('=')[0]
a = [t for t in a if t.split('=')[0] != key]
if op == 'add': a.append(tok)
d['NVRAM']['Add'][g]['boot-args'] = ' '.join(a)
plistlib.dump(d, open(f, 'wb'), sort_keys=False)
PY
  "$OCV" "$f" | tail -1
  echo "$p: $1 $2 (backup $BK/config-$p-x3bootarg-$TS.plist)"
done
