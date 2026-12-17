#!/bin/zsh
# Show "Maximum Capacity" in System Settings > Battery > Battery Health (i) on x86_64 macOS 26.7.3.
# PowerPreferences.appex (x86_64) hard-codes supportsSetting:15 (= Maximum Capacity) to NO; the only
# override is its built-in demo-mode switch, read from user defaults domain com.apple.powerlogd.
# SIDE EFFECT while on: PowerPreferences' setSetting:* calls become no-ops, so changes made in the
# Battery pane (e.g. Optimized Charging, Low Power Mode menu) do NOT apply. Run maxcap-ui-off.sh to undo.
# User-level preference only: no sudo, no NVRAM, no kext. The value shown is powerd's own NCC (currently 100 %).
set -e
defaults write com.apple.powerlogd BUI_DEMO_MODE -bool true
defaults write com.apple.powerlogd BUI_DEMO_ENABLED_0_15 -bool true   # format BUI_DEMO_ENABLED_<source>_<setting>, source 0 = AC
killall "System Settings" 2>/dev/null || true
echo "On. Reopen System Settings > Battery > Battery Health (i)."
