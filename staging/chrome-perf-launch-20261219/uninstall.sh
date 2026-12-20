#!/bin/zsh
# Removes "Google Chrome (GPU).app", its login item, and makes Google Chrome the default browser again.
set -uo pipefail
cd "${0:A:h}"
DST="$HOME/Applications/Google Chrome (GPU).app"
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

osascript -e 'tell application "System Events" to delete (every login item whose name is "Google Chrome (GPU)")' >/dev/null 2>&1 \
  && echo "login item removed" || echo "no login item removed (check System Settings > General > Login Items)"
echo "Restoring Google Chrome as default browser (confirm the macOS dialog)..."
/usr/bin/swift set-default.swift "/Applications/Google Chrome.app" || echo "set the default browser in System Settings > Desktop & Dock"
[[ -d $DST ]] && "$LSR" -u "$DST"
rm -rf "${DST:?}" && echo "removed: $DST"
echo "Remove the \"Google Chrome (GPU)\" Dock item by hand and pin Google Chrome again if wanted."
