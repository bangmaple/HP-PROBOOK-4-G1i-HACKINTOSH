#!/usr/bin/env bash
# Download third-party kexts into an isolated dir (untrusted downloads).
set -euo pipefail
cd /mnt/c/Users/Administrator/hackintosh/tools/dl

get() {
  curl -sSL -o "$1.zip" "$2"
  rm -rf "$1"
  python3 -I -m zipfile -e "$1.zip" "$1/"
  echo "$1.zip sha256=$(sha256sum "$1.zip" | cut -c1-16)"
}

get RTL8111  https://github.com/Mieze/RTL8111_driver_for_OS_X/releases/download/v3.0.0/RealtekRTL8111-V3.0.0.zip
get AppleALC https://github.com/acidanthera/AppleALC/releases/download/1.9.8/AppleALC-1.9.8-RELEASE.zip
get NVMeFix  https://github.com/acidanthera/NVMeFix/releases/download/1.1.3/NVMeFix-1.1.3-RELEASE.zip

find RTL8111 AppleALC NVMeFix ECEnabler -maxdepth 4 -name '*.kext' -not -path '*Debug*' | while read -r k; do
  v=$(grep -A1 CFBundleShortVersionString "$k/Contents/Info.plist" | tail -1 | sed 's/[^0-9.]//g')
  echo "$k $v"
done
