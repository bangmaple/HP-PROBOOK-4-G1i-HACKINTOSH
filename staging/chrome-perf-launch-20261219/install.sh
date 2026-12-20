#!/bin/zsh
# Installs "Google Chrome (GPU).app" into ~/Applications, makes it the default browser
# and a login item. Chrome.app itself is not touched. Undo: ./uninstall.sh
set -euo pipefail
cd "${0:A:h}"
SRC="build/Google Chrome (GPU).app"
DST="$HOME/Applications/Google Chrome (GPU).app"
CHROME="/Applications/Google Chrome.app"
LIB=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister

shasum -a 256 -c SHA256SUMS --quiet || { echo "SHA256SUMS mismatch, aborting"; exit 1; }
[[ -r $LIB ]] || { echo "missing $LIB"; exit 1; }
[[ -d $CHROME ]] || { echo "missing $CHROME"; exit 1; }

mkdir -p "$HOME/Applications"
rm -rf "${DST:?}"
cp -R "$SRC" "$DST"
cp "$CHROME/Contents/Resources/app.icns" "$DST/Contents/Resources/app.icns"   # Chrome's own icon, local copy
codesign -s - -f "$DST" && codesign -v --strict "$DST"
xattr -dr com.apple.quarantine "$DST" 2>/dev/null || true
"$LSR" -f "$DST"
echo "installed: $DST"

echo "Setting default browser (confirm the macOS dialog: choose \"Google Chrome (GPU)\")..."
/usr/bin/swift set-default.swift "$DST" || echo "default browser not changed; set it in System Settings > Desktop & Dock > Default web browser"

osascript -e 'tell application "System Events" to make login item at end with properties {path:"'"$DST"'", hidden:false}' >/dev/null \
  && echo "login item added" || echo "login item not added (allow Terminal to control System Events, or add it in System Settings > General > Login Items)"

cat <<'TXT'

Manual steps (one time):
  1. Dock: drag "Google Chrome (GPU)" from ~/Applications into the Dock, then remove the plain
     "Google Chrome" Dock item (right-click > Options > uncheck Keep in Dock).
  2. Quit Chrome (Cmd-Q) and start it from the new Dock item. Then run ./verify.sh
  3. Optional: System Settings > General > Login Items keeps "Google Chrome (GPU)"; if macOS also
     reopens windows at login, quit Chrome before logging out so it is not restored without the env.
TXT
