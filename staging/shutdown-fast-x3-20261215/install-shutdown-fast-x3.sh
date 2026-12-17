#!/bin/bash
# shutdown-fast-x3-20261215: XeGfx core afac5f62 = the INSTALLED core 2edff6a7 (X3 rev 1) + fastclose (patches/20 =
# shutdown-fast-20261215 patch 06): with NVRAM xegfx-fastclose = 1, i915 postclose leaves a closing client's freed GEM
# objects to mm.free_work instead of freeing them on the exiting thread (the WindowServer shutdown stall).
#   bash      install-shutdown-fast-x3.sh status
#   sudo bash install-shutdown-fast-x3.sh core            core afac5f62 (rev 1 + fastclose) -> install-video-system.sh core; reboot
#   sudo bash install-shutdown-fast-x3.sh core-rev2       optional instead: core aa631f7b (X3 rev 2 c208c250 + fastclose); reboot
#   sudo bash install-shutdown-fast-x3.sh nvram on|off    NVRAM xegfx-fastclose = 4-byte 1 / deleted; reboot
#   sudo bash install-shutdown-fast-x3.sh core-restore    put the previously installed core 2edff6a7 back + delete the key; reboot
# One change per boot: core first (behaves exactly like 2edff6a7 without the key), reboot, then nvram on, reboot.
# Only the Auxiliary KC is rebuilt (via arc-xegfx/install-video-system.sh core). Never use install-video-system.sh --off.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AX="$(cd "$HERE/../arc-xegfx" && pwd)"
SAVE=/var/db/hp-xegfx-shutdown-fast-x3
VSYS_CORE="$AX/video-system/core/XeGfx.kext"
LE_CORE=/Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx
SHA_BASE=2edff6a7c4260e7f10898f9069e69450ddf56a950aac4a662854488c95a749f8   # installed 12-15 (X3 rev 1)
SHA_REV2=c208c2504d28f6d201f69ec71f32cf4acf001f5589cf1036aa1256cc94341e06   # staged X3 rev 2 (extdisp-extend)
SHA_NEW=afac5f62ea8bf15288d154dd96e1075974b477eb301cd2d600b7aca693e94530    # rev 1 + fastclose
SHA_NEW2=aa631f7b9a159373f0cb158c2d7bd1c593d0d473d6742f108c2abbce5238714c   # rev 2 + fastclose
UUID_BASE=3771DCB0-28B1-3766-8317-5A438AE887E8
UUID_REV2=418903C9-5A3C-34C6-AF53-5E540A3C67F4
UUID_NEW=3E28C9E4-5D5D-37ED-A10D-42A0F4517751
UUID_NEW2=C33CB259-836F-358E-A363-FACA2E753BAC
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
core_uuid() {
  { kmutil showloaded --bundle-identifier org.watchthelight.XeGfx 2>/dev/null; kextstat -l -b org.watchthelight.XeGfx 2>/dev/null; } |
    awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/) print $i}' | head -1
}
core_name() { case "$1" in $UUID_BASE) echo "2edff6a7 (X3 rev 1)";; $UUID_REV2) echo "c208c250 (X3 rev 2)";;
  $UUID_NEW) echo "afac5f62 (X3 rev 1 + fastclose)";; $UUID_NEW2) echo "aa631f7b (X3 rev 2 + fastclose)";; "") echo "not loaded";; *) echo OTHER;; esac; }
verify_bundle() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }; }
core_swap() {   # core_swap <kext> <sha>
  [ "$(sha "$1/Contents/MacOS/XeGfx")" = "$2" ] || { echo "$1 is not $2" >&2; exit 1; }
  mkdir -p "$SAVE"
  if [ -d "$VSYS_CORE" ] && [ ! -d "$SAVE/video-system-core-before/XeGfx.kext" ]; then
    mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"
    echo "saved the video-system core $(sha "$VSYS_CORE/Contents/MacOS/XeGfx" | cut -c1-8) to $SAVE/video-system-core-before"
  fi
  rm -rf "$VSYS_CORE"; ditto "$1" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha "$LE_CORE")" = "$2" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
}
allowed_now() { case "$(sha "$LE_CORE")" in $SHA_BASE|$SHA_REV2|$SHA_NEW|$SHA_NEW2) ;; *)
  echo "refusing: /Library/Extensions core is $(sha "$LE_CORE" | cut -c1-16), not 2edff6a7/c208c250/afac5f62/aa631f7b" >&2; exit 1;; esac; }
case "${1:-status}" in
status)
  u=$(core_uuid); echo "running XeGfx core: ${u:-?} ($(core_name "$u"))"
  echo "XeGfx on disk: $(sha "$LE_CORE" | cut -c1-16)  (2edff6a7 base, afac5f62 = this, aa631f7b = rev2 variant)"
  echo "nvram xegfx-fastclose: $(nvram xegfx-fastclose 2>/dev/null | awk '{print $2}' || true)"
  /usr/bin/log show --last boot --predicate 'process == "kernel" AND eventMessage CONTAINS "fastclose"' --style compact 2>/dev/null | tail -n +2 | head -4 ;;
core)
  need_root; verify_bundle; allowed_now
  core_swap "$HERE/core/XeGfx.kext" "$SHA_NEW"
  echo "core afac5f62 installed (Aux KC). Without NVRAM xegfx-fastclose it behaves exactly like 2edff6a7. Reboot." ;;
core-rev2)
  need_root; verify_bundle; allowed_now
  core_swap "$HERE/core-rev2/XeGfx.kext" "$SHA_NEW2"
  echo "core aa631f7b (X3 rev 2 + fastclose) installed (Aux KC). Without the key it behaves exactly like c208c250. Reboot." ;;
nvram)
  need_root
  case "${2:-}" in
  on)  case "$(sha "$LE_CORE")" in $SHA_NEW|$SHA_NEW2) ;; *) echo "note: no fastclose core on disk; the key has no effect until one is installed";; esac
       nvram xegfx-fastclose=%01%00%00%00; echo "xegfx-fastclose = 1. Reboot." ;;
  off) nvram -d xegfx-fastclose 2>/dev/null || true; echo "xegfx-fastclose deleted. Reboot." ;;
  *) echo "nvram on|off" >&2; exit 2 ;;
  esac ;;
core-restore)
  need_root; verify_bundle; nvram -d xegfx-fastclose 2>/dev/null || true
  core_swap "$HERE/rollback/XeGfx.kext" "$SHA_BASE"
  echo "core 2edff6a7 (X3 rev 1) reinstalled (Aux KC), xegfx-fastclose deleted. Reboot." ;;
*) echo "status | core | core-rev2 | nvram on|off | core-restore" >&2; exit 2 ;;
esac
