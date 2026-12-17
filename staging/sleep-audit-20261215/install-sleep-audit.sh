#!/bin/bash
# sleep-audit-20261215 installer. ONE step per boot, in this order (see README "Install order"):
#   bash      install-sleep-audit.sh status
#        bash install-sleep-audit.sh batfull  [OCXE|OC]   SSDT-HPBATFULL.aml -> EFI/<P>/ACPI + ACPI/Add entry (no sudo)
#        bash install-sleep-audit.sh s0ix     [OCXE|OC]   S0ixStandby 0.10.5 + ARL C-state meter (no sudo)
#        bash install-sleep-audit.sh ecwake   [OCXE|OC]   HPECWake 1.1.1 (drain sends QR_EC 0x84, not RD_EC 0x80) (no sudo)
#   sudo bash install-sleep-audit.sh accel                XeGfxAccel 0.1.13 (S1 head-5 sleep gate), Aux KC rebuild
#   sudo bash install-sleep-audit.sh core                 XeGfx core bae06ed2 (afac5f62 + S2 pm transition gate)
# Rollback: batfull-off / s0ix-back [P] / ecwake-back [P] / sudo accel-back / sudo core-back. Then reboot.
# Default profile is OCXE only; run again with OC once OCXE has booted fine (keep OC as the fallback until then).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EFI=/Volumes/OCBOOT/EFI
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
BK=$HOME/hackintosh/backups/sleep-audit-20261215
LE=/Library/Extensions
AX=$HOME/hackintosh/usb/arc-xegfx
VSYS_CORE=$AX/video-system/core/XeGfx.kext
SAVE=/var/db/hp-xegfx-sleep-audit
ACC_OLD=99923fcc9728294a6dda6b3dceef8c3a067258ed827f617ad4137a33897976d4
CORE_OLD=afac5f62ea8bf15288d154dd96e1075974b477eb301cd2d600b7aca693e94530
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
check_sums() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }; }
prof() { case "${1:-OCXE}" in OC|OCXE) echo "${1:-OCXE}";; *) echo "profile must be OC or OCXE" >&2; exit 1;; esac; }
validate() { "$OCV" "$EFI/$1/config.plist" | tail -1; }
backup_cfg() { mkdir -p "$BK"; cp "$EFI/$1/config.plist" "$BK/config-$1-$2-$(date +%Y%m%d-%H%M%S).plist"; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new /Library/KernelCollections/AuxiliaryKernelExtensions.kc
  echo "Aux KC rebuilt"
}
case "${1:-status}" in
status)
  for P in OC OCXE; do
    echo "$P: HPECWake $(sha $EFI/$P/Kexts/HPECWake.kext/Contents/MacOS/HPECWake | cut -c1-8)"
    echo "$P: S0ixStandby $(sha $EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby | cut -c1-8)  HPBATFULL $( [ -f $EFI/$P/ACPI/SSDT-HPBATFULL.aml ] && echo present || echo absent)"
  done
  echo "XeGfxAccel $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)  XeGfx core $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8)"
  ioreg -rw0 -c S0ixStandby -d1 | grep -E '"(C-state meter|ARL C-state probe|Battery full state|Sleep count)"' || true
  sysctl -n debug.xegfxaccel_x3 2>/dev/null || true ;;
batfull)
  P=$(prof "${2:-}"); check_sums; backup_cfg "$P" prebatfull
  cp "$HERE/ssdt-hpbatfull/SSDT-HPBATFULL.aml" "$EFI/$P/ACPI/"
  /usr/bin/python3 -I - "$EFI/$P/config.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]; c = plistlib.load(open(p, "rb")); add = c["ACPI"]["Add"]
if not any(a["Path"] == "SSDT-HPBATFULL.aml" for a in add):
    i = next((n + 1 for n, a in enumerate(add) if a["Path"] == "SSDT-HPBATS.aml"), len(add))
    add.insert(i, {"Comment": "sleep-audit-20261215: BAT0.BTST shadow, idle >=97% -> full (AC dark wakes)", "Enabled": True, "Path": "SSDT-HPBATFULL.aml"})
plistlib.dump(c, open(p, "wb"))
PY
  validate "$P"; echo "SSDT-HPBATFULL added to $P. Reboot." ;;
batfull-off)
  P=$(prof "${2:-}"); backup_cfg "$P" prebatfulloff
  /usr/bin/python3 -I - "$EFI/$P/config.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]; c = plistlib.load(open(p, "rb"))
for a in c["ACPI"]["Add"]:
    if a["Path"] == "SSDT-HPBATFULL.aml": a["Enabled"] = False
plistlib.dump(c, open(p, "wb"))
PY
  validate "$P"; echo "SSDT-HPBATFULL disabled in $P. Reboot." ;;
s0ix)
  P=$(prof "${2:-}"); check_sums; mkdir -p "$BK"
  cur=$(sha "$EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby")
  [ "${cur:0:8}" = 72a961bc ] || [ "$cur" = "$(sha "$HERE/s0ix-arl-cstate/S0ixStandby.kext/Contents/MacOS/S0ixStandby")" ] || { echo "installed S0ixStandby is ${cur:0:8}, not 72a961bc (0.10.5 release): stop" >&2; exit 1; }
  [ -d "$BK/S0ixStandby-$P-0.10.5-release.kext" ] || ditto "$EFI/$P/Kexts/S0ixStandby.kext" "$BK/S0ixStandby-$P-0.10.5-release.kext"
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$HERE/s0ix-arl-cstate/S0ixStandby.kext" "$EFI/$P/Kexts/"
  echo "S0ixStandby now $(sha $EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby | cut -c1-8) in $P"; validate "$P"; echo "Reboot (if it panics at boot: pick the other profile, then s0ix-back)." ;;
s0ix-back)
  P=$(prof "${2:-}"); [ -d "$BK/S0ixStandby-$P-0.10.5-release.kext" ] || { echo "no backup for $P" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/S0ixStandby.kext"; cp -R "$BK/S0ixStandby-$P-0.10.5-release.kext" "$EFI/$P/Kexts/S0ixStandby.kext"
  echo "S0ixStandby back to $(sha $EFI/$P/Kexts/S0ixStandby.kext/Contents/MacOS/S0ixStandby | cut -c1-8) in $P. Reboot." ;;
ecwake)
  P=$(prof "${2:-}"); check_sums; mkdir -p "$BK"
  cur=$(sha "$EFI/$P/Kexts/HPECWake.kext/Contents/MacOS/HPECWake")
  [ "${cur:0:8}" = 834c3124 ] || [ "${cur:0:8}" = 108eac75 ] || { echo "installed HPECWake is ${cur:0:8}, not 834c3124 (1.1.0): stop" >&2; exit 1; }
  [ -d "$BK/HPECWake-$P-1.1.0.kext" ] || ditto "$EFI/$P/Kexts/HPECWake.kext" "$BK/HPECWake-$P-1.1.0.kext"
  rm -rf "$EFI/$P/Kexts/HPECWake.kext"; cp -R "$HERE/sensors/HPECWake.kext" "$EFI/$P/Kexts/"
  echo "HPECWake now $(sha $EFI/$P/Kexts/HPECWake.kext/Contents/MacOS/HPECWake | cut -c1-8) in $P"; validate "$P"; echo "Reboot." ;;
ecwake-back)
  P=$(prof "${2:-}"); [ -d "$BK/HPECWake-$P-1.1.0.kext" ] || { echo "no backup for $P" >&2; exit 1; }
  rm -rf "$EFI/$P/Kexts/HPECWake.kext"; cp -R "$BK/HPECWake-$P-1.1.0.kext" "$EFI/$P/Kexts/HPECWake.kext"
  echo "HPECWake back to $(sha $EFI/$P/Kexts/HPECWake.kext/Contents/MacOS/HPECWake | cut -c1-8) in $P. Reboot." ;;
accel)
  need_root; check_sums
  want=$(sha "$HERE/xegfxaccel-sleepgate/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel")
  [ "$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel)" = "$ACC_OLD" ] || { echo "installed accel is not 99923fcc (0.1.12): stop (rebase patch 23 instead)" >&2; exit 1; }
  mkdir -p "$SAVE"; rm -rf "$SAVE/XeGfxAccel.kext"; ditto --noextattr "$LE/XeGfxAccel.kext" "$SAVE/XeGfxAccel.kext"
  rm -rf "$LE/XeGfxAccel.kext"; ditto --noextattr "$HERE/xegfxaccel-sleepgate/XeGfxAccel.kext" "$LE/XeGfxAccel.kext"
  chown -R root:wheel "$LE/XeGfxAccel.kext"; chmod -R go-w "$LE/XeGfxAccel.kext"; codesign --verify "$LE/XeGfxAccel.kext"
  [ "$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel)" = "$want" ]; rebuild_aux; echo "XeGfxAccel 0.1.13 installed. Reboot." ;;
accel-back)
  need_root; [ -d "$SAVE/XeGfxAccel.kext" ] || { echo "no saved accel" >&2; exit 1; }
  rm -rf "$LE/XeGfxAccel.kext"; ditto --noextattr "$SAVE/XeGfxAccel.kext" "$LE/XeGfxAccel.kext"; chown -R root:wheel "$LE/XeGfxAccel.kext"
  rebuild_aux; echo "XeGfxAccel back to $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8). Reboot." ;;
core|core-back)
  need_root; check_sums
  if [ "$1" = core ]; then
    [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_OLD" ] || { echo "installed core is not afac5f62: stop (rebase patch 24 onto it instead)" >&2; exit 1; }
    SRCK="$HERE/xegfx-core-pmtransition/XeGfx.kext"
  else
    SRCK="$HOME/hackintosh/usb/shutdown-fast-x3-20261215/core/XeGfx.kext"
    [ "$(sha $SRCK/Contents/MacOS/XeGfx)" = "$CORE_OLD" ] || { echo "$SRCK is not afac5f62" >&2; exit 1; }
  fi
  want=$(sha "$SRCK/Contents/MacOS/XeGfx")
  mkdir -p "$SAVE"; [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$SRCK" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core      # never --off
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$want" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "XeGfx core $(echo $want | cut -c1-8) installed. Reboot." ;;
*) sed -n 2,9p "$0"; exit 1 ;;
esac
