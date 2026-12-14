#!/usr/bin/env bash
# Second batch: Bluetooth fork 2.5.4 (BT idle suspend) + S0ixStandby (experimental S0ix sleep).
set -euo pipefail
cd /mnt/c/Users/Administrator/hackintosh/tools/dl
get() {
  curl -sSL -o "$1.zip" "$2"; rm -rf "$1"; python3 -I -m zipfile -e "$1.zip" "$1/"
  echo "$1.zip sha256=$(sha256sum "$1.zip" | cut -c1-16)"
}
get IntelBT   https://github.com/lshbluesky/IntelBluetoothFirmware/releases/download/v2.5.4/IntelBluetooth-2.5.4-RELEASE.zip
get S0ix      https://github.com/labrouss/S0ixStandby/releases/download/v0.10.2/S0ixStandby-0.10.2-Release.zip
curl -sSL -o S0ix/SSDT-DEEPIDLE.dsl https://raw.githubusercontent.com/labrouss/S0ixStandby/v0.10.2/acpi/SSDT-DEEPIDLE.dsl
find IntelBT S0ix -maxdepth 3 -name '*.kext' -not -path '*__MACOSX*' | while read -r k; do
  v=$(grep -A1 CFBundleShortVersionString "$k/Contents/Info.plist" | tail -1 | sed 's/[^0-9.]//g')
  libs=$(sed -n '/OSBundleLibraries/,/<\/dict>/p' "$k/Contents/Info.plist" | grep '<key>' | sed 's/.*<key>\(.*\)<\/key>.*/\1/' | grep -v OSBundleLibraries | paste -sd, -)
  echo "$k $v libs=[$libs]"
done
