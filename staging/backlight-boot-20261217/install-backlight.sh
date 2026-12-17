#!/bin/bash
# backlight-boot-20261217: saved brightness at the login window (XeGfxDisplay B2) + brightness keys back to macOS.
# ONE change per step; each step says whether it needs a reboot.
#   bash      install-backlight.sh status       read-only: installed display, NVRAM keys, agent, this boot's B1/B2 lines
#   sudo bash install-backlight.sh agent-off    stop + park the xebrightkeys LaunchAgent (no reboot; keys go to macOS)
#   sudo bash install-backlight.sh kexts        XeGfxDisplay 0.7.4 (1069dd38) -> /L/E + Aux KC (inert until 'on')
#   sudo bash install-backlight.sh on           NVRAM xegfx-disp-blsave=1, seed xegfx-disp-bllevel (reboot to test)
#   sudo bash install-backlight.sh off          kill switch: NVRAM xegfx-disp-blsave=0 (B1 exactly as 0.7.3)
#   sudo bash install-backlight.sh kexts-back   XeGfxDisplay 0.7.3 (b58682cf) back -> /L/E + Aux KC
#   sudo bash install-backlight.sh agent-on     put the xebrightkeys LaunchAgent back
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is never touched.  Previous kext and the agent plist are
# kept in /var/db/hp-backlight-boot/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-backlight-boot
AGENT=/Library/LaunchAgents/org.hp.xebrightkeys.plist
DISP_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  display-backlight\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")
DISP_OLD=b58682cf73ccd9ee613e35e4c49562ff5d65420c5cc403c21b67932a428ba22c
U=$HOME; [ -n "${SUDO_USER:-}" ] && U=$(eval echo "~$SUDO_USER")
DISP_OLD_STAGED=$U/hackintosh/usb/boot-logo-20261217/display-fastboot/XeGfxDisplay.kext
GUI_UID=$(stat -f %u /dev/console)
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
swap() {  # $1 source kext, $2 expected sha, $3 $4 the two shas allowed to be installed now
  local dst=$LE/XeGfxDisplay.kext bin=Contents/MacOS/XeGfxDisplay cur
  [ "$(sha "$1/$bin")" = "$2" ] || { echo "source $1 is not ${2:0:8}" >&2; exit 1; }
  cur=$(sha "$dst/$bin")
  [ "$cur" = "$3" ] || [ "$cur" = "$4" ] || { echo "installed XeGfxDisplay is ${cur:0:8}, not ${3:0:8} / ${4:0:8}: refusing (another change landed; rebuild patch 48 on it)" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfxDisplay-${cur:0:8}.kext" ] || ditto --noextattr "$dst" "$SAVE/XeGfxDisplay-${cur:0:8}.kext"
  rm -rf "$dst"; ditto --noextattr "$1" "$dst"; chown -R root:wheel "$dst"; chmod -R go-w "$dst"
}
case "${1:-status}" in
status)
  echo "installed display: $(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | cut -c1-8)  (new ${DISP_NEW:0:8}, old ${DISP_OLD:0:8})"
  echo "NVRAM: $(nvram xegfx-disp-blsave 2>/dev/null || echo 'xegfx-disp-blsave absent') | $(nvram xegfx-disp-bllevel 2>/dev/null || echo 'xegfx-disp-bllevel absent')"
  echo "xebrightkeys agent: $([ -f "$AGENT" ] && echo installed || echo parked) / $(pgrep -q xebrightkeys && echo running || echo 'not running')"
  echo "macOS now: $(ioreg -r -c AppleBacklightDisplay -w0 | grep -o '"linear-brightness"={[^}]*}\|"brightness"={[^}]*}' | tr '\n' ' ')"
  bt=$(sysctl -n kern.boottime | sed -n 's/.*sec = \([0-9]*\),.*/\1/p')
  /usr/bin/log show --start "$(date -r "$bt" '+%Y-%m-%d %H:%M:%S')" \
    --predicate 'process == "kernel" AND (eventMessage CONTAINS "B2:" OR eventMessage CONTAINS "B1: panel" OR eventMessage CONTAINS "B1: brightness" OR eventMessage CONTAINS "B1 backlight present")' \
    --style compact 2>/dev/null | grep -v '^Timestamp' | awk '{ t = $2; $1 = $2 = $3 = $4 = $5 = ""; print t $0 }' | tail -20 ;;
agent-off) need_root
  [ -f "$AGENT" ] || { echo "agent already parked"; exit 0; }
  launchctl bootout "gui/$GUI_UID" "$AGENT" 2>/dev/null || true
  mkdir -p "$SAVE"; mv "$AGENT" "$SAVE/org.hp.xebrightkeys.plist"
  echo "xebrightkeys stopped and parked (binaries stay in /usr/local/bin). Brightness keys now go to macOS: try them now." ;;
agent-on) need_root
  [ -f "$SAVE/org.hp.xebrightkeys.plist" ] || { echo "no parked agent in $SAVE" >&2; exit 1; }
  mv "$SAVE/org.hp.xebrightkeys.plist" "$AGENT"; chown root:wheel "$AGENT"; chmod 644 "$AGENT"
  launchctl bootstrap "gui/$GUI_UID" "$AGENT" 2>/dev/null || true; echo "xebrightkeys agent back" ;;
kexts) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap "$HERE/display-backlight/XeGfxDisplay.kext" "$DISP_NEW" "$DISP_OLD" "$DISP_NEW"
  rebuild_aux; echo "installed (inert until 'on'). Reboot, then: bash $0 status" ;;
kexts-back) need_root
  d="$SAVE/XeGfxDisplay-${DISP_OLD:0:8}.kext"; [ -d "$d" ] || d="$DISP_OLD_STAGED"
  swap "$d" "$DISP_OLD" "$DISP_NEW" "$DISP_OLD"
  rebuild_aux; echo "XeGfxDisplay 0.7.3 back. Reboot." ;;
on) need_root
  [ "$(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay)" = "$DISP_NEW" ] || { echo "run 'sudo bash $0 kexts' and reboot first" >&2; exit 1; }
  # seed: macOS's own value (CoreBrightness drives linear-brightness), else xebright's last saved level; 5..100
  p=$(ioreg -r -c AppleBacklightDisplay -w0 | sed -n 's/.*"linear-brightness"={"min"=0,"max"=100,"value"=\([0-9]*\)}.*/\1/p' | head -1)
  [ -z "$p" ] && [ -s /var/db/xegfx/brightness ] && p=$(tr -dc 0-9 < /var/db/xegfx/brightness)
  p=${p:-50}; [ "$p" -lt 5 ] && p=5; [ "$p" -gt 100 ] && p=100
  nvram xegfx-disp-bllevel="$(printf '%%%02x%%00%%00%%00' "$p")"
  nvram xegfx-disp-blsave=%01%00%00%00
  echo "on: seed $p %. $(nvram xegfx-disp-blsave) | $(nvram xegfx-disp-bllevel). Reboot to see it at the login window." ;;
off) need_root; nvram xegfx-disp-blsave=%00%00%00%00; echo "off: B1 behaves as 0.7.3 from the next boot" ;;
*) sed -n 2,11p "$0"; exit 1 ;;
esac
