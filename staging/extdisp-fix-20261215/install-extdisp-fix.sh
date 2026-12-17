#!/bin/bash
# extdisp-fix-20261215: X2 core (core 216c87ee + DSB off / pipe B vblank reset / pipe A health check + rollback for the
# X1 mirror).  One change per boot.
#   bash      install-extdisp-fix.sh status          read-only: running core, disk core, NVRAM gates, last X1/X2 lines
#   sudo bash install-extdisp-fix.sh core            this core 5b1869b3 -> arc-xegfx install-video-system.sh core (Aux KC); reboot
#   sudo bash install-extdisp-fix.sh ext {1|2|off}   NVRAM xegfx-disp-ext: 1 HDMI, 2 HDMI + Type-C DP, off = delete; reboot
#   sudo bash install-extdisp-fix.sh core-restore    core 216c87ee back (video-prores-mp4v-20261215/core) + delete xegfx-disp-ext; reboot
# The core refuses to install unless the RUNNING core is 216c87ee (47C81B70) or this one.  Turning things off is always allowed.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AX="$(cd "$HERE/../arc-xegfx" && pwd)"
VP="$(cd "$HERE/../video-prores-mp4v-20261215" && pwd)"
VSYS_CORE="$AX/video-system/core/XeGfx.kext"
SAVE=/var/db/hp-xegfx-extdisp-fix
UUID_BASE=47C81B70-64A3-344B-A2B1-D3333C69A4CA
UUID_NEW=B3E719CD-83A9-3EF6-85A1-A70BCBC617A5
SHA_BASE=216c87ee074ca4bbf752a2516d436aeb2c688bf5209a5a0b9476845f83f5317f
SHA_NEW=5b1869b38346293e213450cc451637faa78e41c41a6f6f97dfa150225680b85c
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
core_uuid() {
  { kmutil showloaded --bundle-identifier org.watchthelight.XeGfx 2>/dev/null; kextstat -l -b org.watchthelight.XeGfx 2>/dev/null; } |
    awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/) print $i}' | head -1
}
core_name() { case "$1" in $UUID_BASE) echo "216c87ee (prores-mp4v)";; $UUID_NEW) echo "5b1869b3 (extdisp-fix X2)";; "") echo "not loaded";; *) echo OTHER;; esac; }
core_swap() {   # core_swap <kext> <sha>
  [ "$(sha "$1/Contents/MacOS/XeGfx")" = "$2" ] || { echo "$1 is not $2" >&2; exit 1; }
  mkdir -p "$SAVE"
  if [ -d "$VSYS_CORE" ] && [ ! -d "$SAVE/video-system-core-before/XeGfx.kext" ]; then
    mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"
  fi
  rm -rf "$VSYS_CORE"; ditto "$1" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx)" = "$2" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
}
case "${1:-status}" in
status)
  u=$(core_uuid); echo "running XeGfx core: ${u:-?} ($(core_name "$u"))"
  echo "XeGfx on disk: $(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16)  (216c87ee = before, 5b1869b3 = this fix)"
  for k in xegfx-disp-ext xegfx-disp-kms; do echo "nvram $k: $(nvram $k 2>/dev/null | awk '{print $2}' || true)"; done
  /usr/bin/log show --last boot --style compact --predicate 'senderImagePath CONTAINS "XeGfx" AND (eventMessage CONTAINS "X1" OR eventMessage CONTAINS "X2" OR eventMessage CONTAINS "flip_done" OR eventMessage CONTAINS "underrun" OR eventMessage CONTAINS "vblank assertion")' 2>/dev/null | grep -v "VBT child" | tail -20 || true ;;
core)
  need_root
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }
  u=$(core_uuid); case "$u" in $UUID_BASE|$UUID_NEW) ;; *) echo "refusing: running core is ${u:-not loaded} ($(core_name "$u")), need 216c87ee" >&2; exit 1;; esac
  core_swap "$HERE/core/XeGfx.kext" "$SHA_NEW"
  echo "extdisp-fix core installed (Aux KC). Without NVRAM xegfx-disp-ext it behaves exactly like 216c87ee. Reboot, check a normal boot, then 'ext 1'." ;;
ext)
  need_root
  case "${2:-}" in
    1) nvram xegfx-disp-ext=%01%00%00%00 ;;
    2) nvram xegfx-disp-ext=%02%00%00%00 ;;
    off) nvram -d xegfx-disp-ext 2>/dev/null || true ;;
    *) echo "ext 1|2|off" >&2; exit 2 ;;
  esac
  nvram xegfx-disp-ext 2>/dev/null || echo "xegfx-disp-ext unset"; echo "Reboot (external display connected before power-on)." ;;
core-restore)
  need_root
  nvram -d xegfx-disp-ext 2>/dev/null || true
  core_swap "$VP/core/XeGfx.kext" "$SHA_BASE"
  echo "core 216c87ee reinstalled (Aux KC), xegfx-disp-ext deleted. Reboot." ;;
*) sed -n 2,9p "$0"; exit 2 ;;
esac
