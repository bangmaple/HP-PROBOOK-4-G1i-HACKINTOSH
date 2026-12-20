#!/bin/bash
# core19c (XeGfx 0.0.55 + XeGfxAccel 0.1.30) then VoodooHDA 3.7.5d4. One reboot after.
# Usage: sudo bash install-all.sh install|rollback
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "run with sudo" >&2; exit 1; }
C=/Users/bangmaple/hackintosh/usb/display-power-20261220
D=/Users/bangmaple/hackintosh/usb/speaker-volume-20261220
case "${1:-}" in
install)
  (cd "$C/core19c" && shasum -a 256 -c SHA256SUMS)
  (cd "$D" && shasum -a 256 -c SHA256SUMS)
  bash "$C/install-core19c.sh" install
  bash "$D/install-d4.sh" install
  kmutil inspect -a x86_64 -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc | grep -E 'XeGfx|VoodooHDA'
  echo "DONE. Reboot now.";;
rollback)
  bash "$D/install-d4.sh" rollback
  bash "$C/install-core19c.sh" rollback
  echo "Rolled back. Reboot now.";;
*) echo "usage: sudo bash $0 install|rollback" >&2; exit 2;;
esac
