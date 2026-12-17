#!/bin/bash
# sudo bash install-syncobj-fix.sh [install|restore|status]   (default: status)
# Replaces /Library/GPUBundles/xemtl/libdrm.2.dylib 536e644b (camfix) with 8cf9deae = the same source + the
# stale-DRM-fd syncobj fix (libdrm-syncobj-stale-drmfd.patch). One file. Every process that uses the GPU loads it;
# WindowServer loads it at login, so REBOOT after install/restore.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
GB=/Library/GPUBundles/xemtl; F=$GB/libdrm.2.dylib; SAVE=/var/db/hp-xegfx-syncobjfix
OLD=536e644bcc6eecd3b065892fb54e742ee699dbf28ab0d35a7b77c36979bef813
NEW=8cf9deaecc3b44b1157f24e1bf6c97725607ecc2a8e8b4f009db59c8fb17c38c
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -d' ' -f1 || echo absent; }
need_root() { [ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }; }
case "${1:-status}" in
status)
  s=$(sha "$F"); case "$s" in $OLD) n="536e644b (camfix, has the bug)";; $NEW) n="8cf9deae (syncobj-fix)";; *) n="OTHER $s";; esac
  echo "installed libdrm: $n"; ls -l "$SAVE" 2>/dev/null | sed 's/^/  saved: /' || true ;;
install)
  need_root
  [ "$(sha "$HERE/lib/libdrm.2.dylib")" = "$NEW" ] || { echo "staged lib/libdrm.2.dylib is not 8cf9deae" >&2; exit 1; }
  cur=$(sha "$F"); [ "$cur" = "$NEW" ] && { echo "already installed"; exit 0; }
  [ "$cur" = "$OLD" ] || { echo "installed libdrm is $cur, not 536e644b: refusing" >&2; exit 1; }
  mkdir -p "$SAVE"; chmod 755 "$SAVE"; cp -p "$F" "$SAVE/libdrm.2.dylib.536e644b"
  install -o root -g wheel -m 755 "$HERE/lib/libdrm.2.dylib" "$F.new" && mv -f "$F.new" "$F"
  [ "$(sha "$F")" = "$NEW" ] || { echo "verify failed" >&2; exit 1; }
  echo "installed libdrm 8cf9deae (backup $SAVE/libdrm.2.dylib.536e644b). Reboot now." ;;
restore)
  need_root
  [ "$(sha "$SAVE/libdrm.2.dylib.536e644b")" = "$OLD" ] || { echo "no valid backup in $SAVE" >&2; exit 1; }
  install -o root -g wheel -m 755 "$SAVE/libdrm.2.dylib.536e644b" "$F.new" && mv -f "$F.new" "$F"
  [ "$(sha "$F")" = "$OLD" ] && echo "restored libdrm 536e644b. Reboot now." ;;
*) echo "usage: sudo bash $0 [install|restore|status]" >&2; exit 2 ;;
esac
