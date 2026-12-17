#!/bin/bash
# Apply the oc-portable EFI change set to ONE OpenCore profile on OCBOOT. Run by the user (no sudo needed:
# OCBOOT is a FAT volume owned by the console user). Default profile is the trial profile OCXE; EFI/OC stays
# untouched until the trial has passed (README.md "Test plan").
#
#   bash install-efi.sh xe-core      [--profile OCXE] [--dry-run]   XeNative + XeGfx core from the EFI (Kernel->Add)
#   bash install-efi.sh xe-core-off  [--profile OCXE] [--dry-run]   remove them again (rollback)
#   bash install-efi.sh gop --profile OCGOP --sync-from OC [--dry-run]
#                                    refresh the GOP/installer profile from the current default profile
#                                    (same kexts/ACPI as OC, UEFIGraphicsFB on, XeGfx gated off)
#                                    (INPLACE=1 env: replace the folder in place when OCBOOT lacks room for a side copy)
#   bash install-efi.sh status
#
# Every write is preceded by a backup in ~/hackintosh/backups/ (config) or a .tgz of the replaced folder,
# and followed by ocvalidate. A failed ocvalidate restores the previous config.plist.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=/Volumes/OCBOOT/EFI
VAL="$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate"
BK="$HOME/hackintosh/backups"
TS="$(date +%Y%m%d-%H%M%S)"
MODE="${1:-status}"; shift || true
PROFILE=OCXE; SYNC=""; DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --profile) PROFILE="$2"; shift 2;;
    --sync-from) SYNC="$2"; shift 2;;
    --dry-run) DRY=1; shift;;
    *) echo "unknown option $1" >&2; exit 2;;
  esac
done
run() { if [ "$DRY" = 1 ]; then echo "DRY: $*"; else "$@"; fi; }
P="$EFI/$PROFILE"
[ -d "$EFI" ] || { echo "OCBOOT not mounted at /Volumes/OCBOOT" >&2; exit 1; }
[ -x "$VAL" ] || { echo "ocvalidate missing: $VAL" >&2; exit 1; }

kexthash() { [ -f "$1/Contents/MacOS/$2" ] && shasum -a 256 "$1/Contents/MacOS/$2" | cut -c1-12 || echo "-"; }
status() {
  for p in OC OCXE OCGOP OCSAFE; do
    [ -f "$EFI/$p/config.plist" ] || continue
    python3 -I - "$EFI/$p/config.plist" "$p" <<'EOF'
import plistlib, sys
c = plistlib.load(open(sys.argv[1], 'rb'))
k = {e['BundlePath']: e['Enabled'] for e in c['Kernel']['Add']}
ba = c['NVRAM']['Add']['7C436110-AB2A-4BBB-A880-FE41995C9F82']['boot-args']
print(f"{sys.argv[2]:7s} XeGfx={k.get('XeGfx.kext','-')} XeNative={k.get('XeNative.kext','-')} "
      f"UEFIGraphicsFB={k.get('UEFIGraphicsFB.kext','-')} xegfxaccelboot={'xegfxaccelboot=1' in ba}")
EOF
    echo "        EFI kext sha: XeGfx $(kexthash "$EFI/$p/Kexts/XeGfx.kext" XeGfx)  XeNative $(kexthash "$EFI/$p/Kexts/XeNative.kext" XeNative)"
  done
  echo "staged: XeGfx $(kexthash "$HERE/Kexts/XeGfx.kext" XeGfx)  XeNative $(kexthash "$HERE/Kexts/XeNative.kext" XeNative)"
  df -h /Volumes/OCBOOT | tail -1
}

apply_cfg() {   # $1 mode  $2 source config
  local tmp; tmp="$(mktemp -d)"
  python3 -I "$HERE/apply_oc_portable.py" "$1" "$2" "$tmp/config.plist"
  "$VAL" "$tmp/config.plist" | tail -1 | grep -q "No issues found" || { "$VAL" "$tmp/config.plist"; rm -rf "$tmp"; echo "ocvalidate failed - nothing written" >&2; exit 1; }
  mkdir -p "$BK"
  run cp -p "$P/config.plist" "$BK/config-$PROFILE-pre-ocportable-$1-$TS.plist"
  run cp "$tmp/config.plist" "$P/config.plist"
  rm -rf "$tmp"
  [ "$DRY" = 1 ] || "$VAL" "$P/config.plist" | tail -1
  echo "backup: $BK/config-$PROFILE-pre-ocportable-$1-$TS.plist"
}

case "$MODE" in
status) status ;;
xe-core)
  [ -d "$P" ] || { echo "no profile $P" >&2; exit 1; }
  [ "$PROFILE" = OC ] && echo "NOTE: writing the DEFAULT profile EFI/OC - only do this after the OCXE trial passed."
  need=$(du -sk "$HERE/Kexts" | cut -f1); free=$(df -k /Volumes/OCBOOT | awk 'NR==2{print $4}')
  [ "$free" -gt $((need + 2048)) ] || { echo "OCBOOT has ${free} KB free, need ${need} KB + 2 MB" >&2; exit 1; }
  for k in XeGfx XeNative; do
    if [ -d "$P/Kexts/$k.kext" ]; then run tar -C "$P/Kexts" -czf "$BK/$PROFILE-$k.kext-$TS.tgz" "$k.kext"; run rm -rf "$P/Kexts/$k.kext"; fi
    run cp -R "$HERE/Kexts/$k.kext" "$P/Kexts/"
  done
  apply_cfg xe-core "$P/config.plist"
  echo "Done. Boot '$PROFILE' once. The Aux KC copies stay in place for the trial (see README test plan)." ;;
xe-core-off)
  apply_cfg xe-core-off "$P/config.plist"
  echo "Entries removed. (Kexts left in $P/Kexts; harmless while not referenced.)" ;;
gop)
  [ -n "$SYNC" ] || { echo "gop needs --sync-from <profile> (normally OC)" >&2; exit 2; }
  [ "$PROFILE" != OC ] && [ "$PROFILE" != OCXE ] || { echo "refusing to turn $PROFILE into the GOP profile" >&2; exit 1; }
  S="$EFI/$SYNC"; [ -f "$S/config.plist" ] || { echo "no $S" >&2; exit 1; }
  need=$(du -sk "$S" | cut -f1); have=$( [ -d "$P" ] && du -sk "$P" | cut -f1 || echo 0 )
  free=$(df -k /Volumes/OCBOOT | awk 'NR==2{print $4}')
  mkdir -p "$BK"
  [ -d "$P" ] && run tar -C "$EFI" -czf "$BK/EFI-$PROFILE-pre-ocportable-gop-$TS.tgz" "$PROFILE"
  if [ "$free" -gt $((need + 2048)) ]; then :            # room for a full side-by-side copy
  elif [ "${INPLACE:-0}" = 1 ] && [ "$free" -gt $((need - have + 2048)) ]; then
    echo "INPLACE=1: removing $P first (backup above)"; run rm -rf "$P"
  else
    echo "OCBOOT: ${free} KB free; a side-by-side copy needs ${need} KB (+2 MB)." >&2
    echo "Free space first (e.g. old /Volumes/OCBOOT/opencore-*.txt logs, ~22 MB), or rerun with INPLACE=1" >&2
    echo "(deletes $P after the .tgz backup, needs $((need - have)) KB more)." >&2; exit 1
  fi
  run rm -rf "$P.new"; run cp -R "$S" "$P.new"
  if [ "$DRY" = 1 ]; then echo "DRY: would write $P/config.plist (gop of $SYNC)"; exit 0; fi
  python3 -I "$HERE/apply_oc_portable.py" gop "$S/config.plist" "$P.new/config.plist"
  "$VAL" "$P.new/config.plist" | tail -1 | grep -q "No issues found" || { rm -rf "$P.new"; echo "ocvalidate failed - $PROFILE unchanged" >&2; exit 1; }
  rm -rf "$P"; mv "$P.new" "$P"
  echo "$PROFILE refreshed from $SYNC (GOP). Backup: $BK/EFI-$PROFILE-pre-ocportable-gop-$TS.tgz" ;;
*) sed -n 2,15p "$0"; exit 2 ;;
esac
