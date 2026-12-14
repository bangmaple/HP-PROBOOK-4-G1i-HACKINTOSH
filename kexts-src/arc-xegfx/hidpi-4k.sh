#!/bin/bash
# sudo bash hidpi-4k.sh on|off|status -- switch the XeGfx eDP takeover (3840x2400 HiDPI backing) for the next
# "OpenCore XeGfx (HP)" boot. Booting "OpenCore (HP macOS)" or SAFE also turns it off.
set -euo pipefail
G=7C436110-AB2A-4BBB-A880-FE41995C9F82
case "${1:-status}" in
  on)  sudo nvram $G:xegfx-disp-kms=%03%00%00%00; echo "on: reboot into 'OpenCore XeGfx (HP)'" ;;
  off) sudo nvram -d $G:xegfx-disp-kms; sudo nvram -d $G:xegfx-disp-bootmode 2>/dev/null || true; echo "off" ;;
  status)
    nvram -p | grep -aE 'xegfx-disp-(kms|bootmode)' || echo "NVRAM: not armed"
    ioreg -l -w0 | grep -oE '"(XeGfxKmsLevel|XeGfxScaledModes)" = [0-9]+' | sort -u
    system_profiler SPDisplaysDataType | grep -E 'Resolution|UI Looks like' ;;
  *) echo "usage: $0 on|off|status"; exit 2 ;;
esac
