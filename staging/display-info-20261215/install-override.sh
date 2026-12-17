#!/bin/bash
# Step 1 (no kext change, no KC rebuild): install the corrected display override for the CMN 0x148d panel.
# The only change vs the installed file: target-default-ppmm (10.07, a Retina value) is removed.
#
#   sudo bash install-override.sh             # back up the installed override, install the new one
#   sudo bash install-override.sh --rollback  # put the backed-up override back
# Takes effect after log out / log in (or a reboot).
set -euo pipefail
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
HERE="$(cd "$(dirname "$0")" && pwd)"
OVR=/Library/Displays/Contents/Resources/Overrides/DisplayVendorID-dae/DisplayProductID-148d
SAVE=/var/db/display-info-20261215
NEW="$HERE/override/DisplayProductID-148d"

if [ "${1:-}" = "--rollback" ]; then
  [ -f "$SAVE/DisplayProductID-148d" ] || { echo "no backup in $SAVE" >&2; exit 1; }
  cp "$SAVE/DisplayProductID-148d" "$OVR"
  chown root:wheel "$OVR"; chmod 644 "$OVR"; plutil -lint "$OVR"
  echo "Restored the previous override. Log out and back in."
  exit 0
fi

plutil -lint "$NEW"
mkdir -p "$SAVE"
[ -f "$SAVE/DisplayProductID-148d" ] || { cp "$OVR" "$SAVE/DisplayProductID-148d"; echo "backup: $SAVE/DisplayProductID-148d"; }
cp "$NEW" "$OVR"
chown root:wheel "$OVR"; chmod 644 "$OVR"
plutil -lint "$OVR"
plutil -p "$OVR" | grep -q target-default-ppmm && { echo "ERROR: ppmm still present" >&2; exit 1; }
echo "Installed. Log out and back in, then check About This Mac and: bash $HERE/verify.sh"
