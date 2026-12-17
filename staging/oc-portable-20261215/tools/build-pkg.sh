#!/bin/bash
# Build HP-OC-Portable.pkg: the kit (post-install.sh + lib + payload) into /Library/Application Support/HPPortable
# plus the one-shot LaunchDaemon org.hp.oc-portable.firstboot. No sudo needed to build.
#   bash tools/build-pkg.sh [--sign "Developer ID Installer: NAME (TEAMID)"]
# startosinstall --installpackage reportedly accepts only SIGNED distribution packages (see README); unsigned,
# the same pkg still works as a one-step installer on a running system (sudo installer -pkg ... -target /).
set -euo pipefail
KIT="$(cd "$(dirname "$0")/.." && pwd)"
SIGN=""; [ "${1:-}" = --sign ] && SIGN="$2"
[ -f "$KIT/payload/payload.tar.gz" ] || { echo "run tools/build-payload.sh first" >&2; exit 1; }
W="$(mktemp -d "$KIT/.pkgroot.XXXXXX")"; trap 'rm -rf "$W"' EXIT
H="$W/root/Library/Application Support/HPPortable"
mkdir -p "$H/lib" "$H/payload" "$W/root/Library/LaunchDaemons"
install -m 755 "$KIT/post-install.sh" "$H/post-install.sh"
install -m 644 "$KIT/lib/manifest.txt" "$H/lib/manifest.txt"
for f in payload.tar.gz payload.sha256 spvcache.tar.gz MANIFEST.txt; do [ -f "$KIT/payload/$f" ] && cp "$KIT/payload/$f" "$H/payload/"; done
cat > "$W/root/Library/LaunchDaemons/org.hp.oc-portable.firstboot.plist" <<'PL'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>org.hp.oc-portable.firstboot</string>
  <key>ProgramArguments</key><array><string>/bin/bash</string><string>/Library/Application Support/HPPortable/post-install.sh</string><string>--firstboot</string><string>--payload</string><string>/Library/Application Support/HPPortable/payload</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><false/>
  <key>StandardOutPath</key><string>/var/log/hp-oc-portable.firstboot.log</string>
  <key>StandardErrorPath</key><string>/var/log/hp-oc-portable.firstboot.log</string>
</dict></plist>
PL
plutil -lint -s "$W/root/Library/LaunchDaemons/org.hp.oc-portable.firstboot.plist"
mkdir -p "$KIT/pkg"
pkgbuild --root "$W/root" --scripts "$KIT/tools/pkg-scripts" --identifier org.hp.oc-portable --version 20261215 \
  --ownership recommended "$W/component.pkg"
if [ -n "$SIGN" ]; then
  productbuild --package "$W/component.pkg" --sign "$SIGN" "$KIT/pkg/HP-OC-Portable.pkg"
else
  productbuild --package "$W/component.pkg" "$KIT/pkg/HP-OC-Portable.pkg"
fi
pkgutil --check-signature "$KIT/pkg/HP-OC-Portable.pkg" || true
shasum -a 256 "$KIT/pkg/HP-OC-Portable.pkg" | tee "$KIT/pkg/HP-OC-Portable.pkg.sha256"
du -h "$KIT/pkg/HP-OC-Portable.pkg"
