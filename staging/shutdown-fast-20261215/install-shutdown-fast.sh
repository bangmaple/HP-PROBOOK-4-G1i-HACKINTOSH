#!/bin/bash
# shutdown-fast-20261215: XeGfx core 406bd940 = running core 216c87ee (idrfix + video patches 03/05) + patch 06
# (i915 postclose leaves a closing client's freed objects to mm.free_work when NVRAM xegfx-fastclose = 1).
#   bash install-shutdown-fast.sh status
#   sudo bash install-shutdown-fast.sh core            core 406bd940 -> install-video-system.sh core (Aux KC); reboot
#   sudo bash install-shutdown-fast.sh nvram on|off    NVRAM xegfx-fastclose = 4-byte 1 / deleted; reboot
#   sudo bash install-shutdown-fast.sh core-restore    put core 216c87ee (video-prores-mp4v bundle) back, NVRAM key deleted; reboot
# One change per boot: core first (behaves exactly like 216c87ee without the key), reboot, then nvram on, reboot.
# Never use install-video-system.sh --off.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AX="$(cd "$HERE/../arc-xegfx" && pwd)"
PRORES="$(cd "$HERE/../video-prores-mp4v-20261215" && pwd)"
SAVE=/var/db/hp-xegfx-shutdown-fast
VSYS_CORE="$AX/video-system/core/XeGfx.kext"
UUID_BASE=47C81B70-64A3-344B-A2B1-D3333C69A4CA     # 216c87ee
UUID_NEW=770269A2-1E00-3399-B708-DEE8B33793D0      # 406bd940
SHA_BASE=216c87ee074ca4bbf752a2516d436aeb2c688bf5209a5a0b9476845f83f5317f
SHA_NEW=406bd940e57fa5e35675fe5b6b8692c11e102fc883b556959d9b04eec894760f
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
core_uuid() {
  { kmutil showloaded --bundle-identifier org.watchthelight.XeGfx 2>/dev/null; kextstat -l -b org.watchthelight.XeGfx 2>/dev/null; } |
    awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/) print $i}' | head -1
}
core_name() { case "$1" in $UUID_BASE) echo "216c87ee (prores-mp4v)";; $UUID_NEW) echo "406bd940 (shutdown-fast)";; "") echo "not loaded";; *) echo OTHER;; esac; }
verify_bundle() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }; }
core_swap() {   # core_swap <kext> <sha>
  [ "$(sha "$1/Contents/MacOS/XeGfx")" = "$2" ] || { echo "$1 is not $2" >&2; exit 1; }
  mkdir -p "$SAVE"
  if [ -d "$VSYS_CORE" ] && [ ! -d "$SAVE/video-system-core-before/XeGfx.kext" ]; then
    mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"
  fi
  rm -rf "$VSYS_CORE"; ditto "$1" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
}
case "${1:-status}" in
status)
  u=$(core_uuid); echo "running XeGfx core: ${u:-?} ($(core_name "$u"))"
  echo "XeGfx on disk: $(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16)  (216c87ee base, 406bd940 shutdown-fast)"
  echo "nvram xegfx-fastclose: $(nvram xegfx-fastclose 2>/dev/null | awk '{print $2}' || true)"
  /usr/bin/log show --last boot --predicate 'process == "kernel" AND eventMessage CONTAINS "fastclose"' --style compact 2>/dev/null | tail -n +2 | head -4 ;;
core)
  need_root; verify_bundle
  case "$(core_uuid)" in $UUID_BASE|$UUID_NEW) ;; *) echo "refusing: running core is $(core_name "$(core_uuid)"); need 216c87ee" >&2; exit 1;; esac
  core_swap "$HERE/core/XeGfx.kext" "$SHA_NEW"
  echo "shutdown-fast core 406bd940 installed (Aux KC). Without NVRAM xegfx-fastclose it behaves exactly like 216c87ee. Reboot." ;;
nvram)
  need_root
  case "${2:-}" in
  on)  [ "$(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx)" = "$SHA_NEW" ] || echo "note: core 406bd940 is not installed on disk; the key has no effect until it is"
       nvram xegfx-fastclose=%01%00%00%00; echo "xegfx-fastclose = 1. Reboot." ;;
  off) nvram -d xegfx-fastclose 2>/dev/null || true; echo "xegfx-fastclose deleted. Reboot." ;;
  *) echo "nvram on|off" >&2; exit 2 ;;
  esac ;;
core-restore)
  need_root; nvram -d xegfx-fastclose 2>/dev/null || true
  core_swap "$PRORES/core/XeGfx.kext" "$SHA_BASE"
  echo "core 216c87ee reinstalled (Aux KC), xegfx-fastclose deleted. Reboot." ;;
*) echo "status | core | nvram on|off | core-restore" >&2; exit 2 ;;
esac
