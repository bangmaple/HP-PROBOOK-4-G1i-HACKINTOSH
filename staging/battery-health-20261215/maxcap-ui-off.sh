#!/bin/zsh
# Undo maxcap-ui-on.sh (restores normal Battery-pane behaviour).
defaults delete com.apple.powerlogd BUI_DEMO_ENABLED_0_15 2>/dev/null || true
defaults delete com.apple.powerlogd BUI_DEMO_MODE 2>/dev/null || true
killall "System Settings" 2>/dev/null || true
echo "Off."
