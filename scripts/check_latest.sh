#!/usr/bin/env bash
# Print latest GitHub release (tag, date, prerelease flag) for every kext/tool repo used by the EFI.
# Usage: bash scripts/check_latest.sh   (GITHUB_TOKEN optional, raises API rate limit)
REPOS="
acidanthera/OpenCorePkg acidanthera/Lilu acidanthera/VirtualSMC acidanthera/WhateverGreen
acidanthera/AppleALC acidanthera/RestrictEvents acidanthera/NVMeFix acidanthera/BrcmPatchRAM
acidanthera/VoodooPS2 acidanthera/BrightnessKeys acidanthera/CPUFriend acidanthera/CpuTscSync
acidanthera/HibernationFixup acidanthera/FeatureUnlock acidanthera/RTCMemoryFixup acidanthera/OcBinaryData
averycblack/ECEnabler Mieze/RTL8111_driver_for_OS_X
OpenIntelWireless/itlwm OpenIntelWireless/IntelBluetoothFirmware laobamac/itlwm
VoodooI2C/VoodooI2C b00t0x/CpuTopologyRebuild USBToolBox/kext dortania/OpenCore-Legacy-Patcher
watchthelight-labs/WTLIntelGfx change-48/HONOR-MagicBook-Art-14-2025-Hackintosh
"
AUTH=()
[ -n "${GITHUB_TOKEN:-}" ] && AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN")
for r in $REPOS; do
  j=$(curl -sL "${AUTH[@]}" "https://api.github.com/repos/$r/releases?per_page=1")
  tag=$(printf '%s' "$j" | grep -m1 '"tag_name"' | cut -d'"' -f4)
  date=$(printf '%s' "$j" | grep -m1 '"published_at"' | cut -d'"' -f4 | cut -c1-10)
  pre=$(printf '%s' "$j" | grep -m1 '"prerelease"' | grep -o 'true\|false')
  if [ -z "$tag" ]; then
    msg=$(printf '%s' "$j" | grep -m1 '"message"' | cut -d'"' -f4)
    push=$(curl -sL "${AUTH[@]}" "https://api.github.com/repos/$r" | grep -m1 '"pushed_at"' | cut -d'"' -f4 | cut -c1-10)
    printf '%-48s %-22s %s\n' "$r" "no-release" "${msg:-} last-push=${push:-?}"
  else
    printf '%-48s %-22s %s %s\n' "$r" "$tag" "$date" "$([ "$pre" = true ] && echo PRE)"
  fi
done
