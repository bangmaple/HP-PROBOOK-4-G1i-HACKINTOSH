#!/bin/bash
# sudo bash hidpi-enable.sh : turn on HiDPI modes for the internal panel (WindowServer flag + display override).
# Takes effect after logout/login or reboot. Then: System Settings > Displays > "1920 x 1200" (HiDPI, 3840x2400).
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
OVR=/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-dae
defaults write /Library/Preferences/com.apple.windowserver.plist DisplayResolutionEnabled -bool true
mkdir -p "$OVR"; cp "$HERE/hidpi/DisplayProductID-148d" "$OVR/DisplayProductID-148d"
chown root:wheel "$OVR/DisplayProductID-148d"; chmod 644 "$OVR/DisplayProductID-148d"
plutil -lint "$OVR/DisplayProductID-148d"
echo "DisplayResolutionEnabled=$(defaults read /Library/Preferences/com.apple.windowserver.plist DisplayResolutionEnabled)"
echo "Log out and back in (or reboot into 'OpenCore XeGfx (HP)') to see the HiDPI sizes."
