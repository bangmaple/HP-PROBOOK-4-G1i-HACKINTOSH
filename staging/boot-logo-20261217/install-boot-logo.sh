#!/bin/bash
# boot-logo-20261217: no black flicker when XeGfx takes the panel over at boot.  ONE change per boot.
#   bash      install-boot-logo.sh status          read-only: installed core/display, flag, this boot's fastboot lines
#   sudo bash install-boot-logo.sh kexts           core efc001e2 + XeGfxDisplay 0.7.3 b58682cf -> /L/E + Aux KC
#                                                  (inert until the flag is set: same behaviour as e5148648 / 148625e7)
#   bash      install-boot-logo.sh fastboot N|off  boot-arg xegfxfastboot=N in OCXE config.plist (no sudo)
#                                                  1 copy the logo into the takeover placeholder (core)
#                                                  3 + commit the firmware mode as a fastset instead of a modeset (core)
#                                                  7 + copy the logo into XeGfxDisplay's scanout before its first present
#   sudo bash install-boot-logo.sh core2           core 1d826838 (= efc001e2 + patch 49: vblank on before the fastset,
#                                                  100 ms vblank check, 150 ms commit limit) -> /L/E + Aux KC.  Needed for 3/7.
#   sudo bash install-boot-logo.sh core2-back      core efc001e2 back
#   sudo bash install-boot-logo.sh core3           core b2da453a (= 1d826838 + patch 50: pipe A DE IRQ enables, 2-interrupt check,
#                                                  nonblocking fastset with a real 150 ms bound).  Needed for 3/7.
#   sudo bash install-boot-logo.sh core3-back      core 1d826838 back
#   sudo bash install-boot-logo.sh core4           core 47d5db74 (= b2da453a + patch 51: 150 ms bound counted from the queued
#                                                  commit, timing/hw_done log)
#   sudo bash install-boot-logo.sh core4-back      core b2da453a back
#   sudo bash install-boot-logo.sh core5           core 6eec95ee (= 47d5db74 + patch 52: no LUT reload, queued commit tail run inline)
#   sudo bash install-boot-logo.sh core5-back      core 47d5db74 back
#   sudo bash install-boot-logo.sh core6           core 7b0a6965 (= 6eec95ee + patch 53: no DSB for the fastboot commit)
#   sudo bash install-boot-logo.sh core6-back      core 6eec95ee back
#   sudo bash install-boot-logo.sh kexts-back      core e5148648 + XeGfxDisplay 148625e7 back -> /L/E + Aux KC
# Kill switch without sudo: `fastboot off` (or pick "OC" instead of "OCXE" at the picker).  Only the Auxiliary KC is
# rebuilt; BootKernelExtensions.kc is never touched.  Previous kexts are kept in /var/db/hp-boot-logo/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-boot-logo
CORE_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-fastboot\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
DISP_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  display-fastboot\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")
CORE2=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-fastboot2\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
CORE3=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-fastboot3\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
CORE4=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-fastboot4\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
CORE5=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-fastboot5\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
CORE6=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-fastboot6\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
CORE_OLD=e5148648d3d401750b54deba0580d15528b2f5e6e7b6bd1e03043298fb57d3e6
DISP_OLD=148625e71a855fd4935c0bbe8e42f8457bf7b8bac713a1bc4f2e54b4861c7f50
U=$HOME; [ -n "${SUDO_USER:-}" ] && U=$(eval echo "~$SUDO_USER")
CORE_OLD_STAGED=$U/hackintosh/usb/xegfx-s0ix-20261216/core-s0ix45/XeGfx.kext
DISP_OLD_STAGED=$U/hackintosh/usb/extdisp-extend-20261215/display-x7b/XeGfxDisplay.kext
EFI=${BL_EFI:-/Volumes/OCBOOT/EFI}; CFG="$EFI/OCXE/config.plist"
OCV=$U/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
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
swap() {  # $1 bundle name, $2 source kext, $3 expected sha, $4 $5 the two shas allowed to be installed now
  local dst=$LE/$1.kext bin=Contents/MacOS/$1 cur
  [ "$(sha "$2/$bin")" = "$3" ] || { echo "source $2 is not ${3:0:8}" >&2; exit 1; }
  cur=$(sha "$dst/$bin")
  [ "$cur" = "$4" ] || [ "$cur" = "$5" ] || { echo "installed $1 is ${cur:0:8}, not ${4:0:8} / ${5:0:8}: refusing (another change landed; rebuild on it)" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/$1-${cur:0:8}.kext" ] || ditto --noextattr "$dst" "$SAVE/$1-${cur:0:8}.kext"
  rm -rf "$dst"; ditto --noextattr "$2" "$dst"; chown -R root:wheel "$dst"; chmod -R go-w "$dst"
}
bootargs() {  # <add|del|show> [token]: OCXE NVRAM Add 7C436110-... boot-args only
  /usr/bin/python3 -I - "$CFG" "$@" <<'PY'
import plistlib, sys
cfg, op = sys.argv[1], sys.argv[2]; tok = sys.argv[3] if len(sys.argv) > 3 else ""
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
p = plistlib.load(open(cfg, "rb")); ba = p["NVRAM"]["Add"][G]["boot-args"]; args = ba.split()
if op == "show":
    print("OCXE boot-args %d bytes; %s" % (len(ba.encode()), " ".join(a for a in args if a.startswith("xegfxfastboot")) or "xegfxfastboot not set"))
    sys.exit(0)
key = tok.split("=")[0]; n = len(args)
args = [a for a in args if a.split("=")[0] != key]
if op == "add": args.append(tok)
elif len(args) == n: print("not there: %s" % key); sys.exit(0)
new = " ".join(args)
if len(new.encode()) > 1000: sys.exit("boot-args would be %d bytes (kernel truncates at 1023): stop" % len(new.encode()))
p["NVRAM"]["Add"][G]["boot-args"] = new; plistlib.dump(p, open(cfg, "wb"))
print("%s %s: boot-args now %d bytes" % (op, tok or key, len(new.encode())))
PY
}
case "${1:-status}" in
status)
  echo "installed core:    $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8)  (core6 ${CORE6:0:8}, core5 ${CORE5:0:8}, core4 ${CORE4:0:8}, core3 ${CORE3:0:8}, core2 ${CORE2:0:8}, new ${CORE_NEW:0:8}, old ${CORE_OLD:0:8})"
  echo "installed display: $(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | cut -c1-8)  (new ${DISP_NEW:0:8}, old ${DISP_OLD:0:8})"
  echo "running boot-args: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^xegfxfastboot' || echo 'no xegfxfastboot')"
  [ -f "$CFG" ] && bootargs show || true
  bt=$(sysctl -n kern.boottime | sed -n 's/.*sec = \([0-9]*\),.*/\1/p')
  /usr/bin/log show --start "$(date -r "$bt" '+%Y-%m-%d %H:%M:%S')" --end "$(date -r $((bt + 120)) '+%Y-%m-%d %H:%M:%S')" \
    --predicate 'process == "kernel" AND (eventMessage CONTAINS "fastboot" OR eventMessage CONTAINS "kms: commit" OR eventMessage CONTAINS "kms: committed" OR eventMessage CONTAINS "first present" OR eventMessage CONTAINS "timed out")' \
    --style compact 2>/dev/null | grep -v '^Timestamp' | awk '{ t = $2; $1 = $2 = $3 = $4 = $5 = ""; print t $0 }' ;;
kexts) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap XeGfx "$HERE/core-fastboot/XeGfx.kext" "$CORE_NEW" "$CORE_OLD" "$CORE_NEW"
  swap XeGfxDisplay "$HERE/display-fastboot/XeGfxDisplay.kext" "$DISP_NEW" "$DISP_OLD" "$DISP_NEW"
  rebuild_aux; echo "installed (inert until 'fastboot N'). Reboot to OCXE, then: bash $0 status" ;;
core2) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap XeGfx "$HERE/core-fastboot2/XeGfx.kext" "$CORE2" "$CORE_NEW" "$CORE2"
  rebuild_aux; echo "core ${CORE2:0:8} installed. Reboot to OCXE." ;;
core3) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap XeGfx "$HERE/core-fastboot3/XeGfx.kext" "$CORE3" "$CORE2" "$CORE3"
  rebuild_aux; echo "core ${CORE3:0:8} installed. Reboot to OCXE." ;;
core4) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap XeGfx "$HERE/core-fastboot4/XeGfx.kext" "$CORE4" "$CORE3" "$CORE4"
  rebuild_aux; echo "core ${CORE4:0:8} installed. Reboot to OCXE." ;;
core5) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap XeGfx "$HERE/core-fastboot5/XeGfx.kext" "$CORE5" "$CORE4" "$CORE5"
  rebuild_aux; echo "core ${CORE5:0:8} installed. Reboot to OCXE." ;;
core6) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap XeGfx "$HERE/core-fastboot6/XeGfx.kext" "$CORE6" "$CORE5" "$CORE6"
  rebuild_aux; echo "core ${CORE6:0:8} installed. Reboot to OCXE." ;;
core6-back) need_root
  c="$SAVE/XeGfx-${CORE5:0:8}.kext"; [ -d "$c" ] || c="$HERE/core-fastboot5/XeGfx.kext"
  swap XeGfx "$c" "$CORE5" "$CORE6" "$CORE5"
  rebuild_aux; echo "core ${CORE5:0:8} back. Reboot." ;;
core5-back) need_root
  c="$SAVE/XeGfx-${CORE4:0:8}.kext"; [ -d "$c" ] || c="$HERE/core-fastboot4/XeGfx.kext"
  swap XeGfx "$c" "$CORE4" "$CORE5" "$CORE4"
  rebuild_aux; echo "core ${CORE4:0:8} back. Reboot." ;;
core4-back) need_root
  c="$SAVE/XeGfx-${CORE3:0:8}.kext"; [ -d "$c" ] || c="$HERE/core-fastboot3/XeGfx.kext"
  swap XeGfx "$c" "$CORE3" "$CORE4" "$CORE3"
  rebuild_aux; echo "core ${CORE3:0:8} back. Reboot." ;;
core3-back) need_root
  c="$SAVE/XeGfx-${CORE2:0:8}.kext"; [ -d "$c" ] || c="$HERE/core-fastboot2/XeGfx.kext"
  swap XeGfx "$c" "$CORE2" "$CORE3" "$CORE2"
  rebuild_aux; echo "core ${CORE2:0:8} back. Reboot." ;;
core2-back) need_root
  c="$SAVE/XeGfx-${CORE_NEW:0:8}.kext"; [ -d "$c" ] || c="$HERE/core-fastboot/XeGfx.kext"
  swap XeGfx "$c" "$CORE_NEW" "$CORE2" "$CORE_NEW"
  rebuild_aux; echo "core ${CORE_NEW:0:8} back. Reboot." ;;
kexts-back) need_root
  c="$SAVE/XeGfx-${CORE_OLD:0:8}.kext"; [ -d "$c" ] || c="$CORE_OLD_STAGED"
  d="$SAVE/XeGfxDisplay-${DISP_OLD:0:8}.kext"; [ -d "$d" ] || d="$DISP_OLD_STAGED"
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE2" ] && swap XeGfx "$c" "$CORE_OLD" "$CORE2" "$CORE2" || swap XeGfx "$c" "$CORE_OLD" "$CORE_NEW" "$CORE_OLD"
  swap XeGfxDisplay "$d" "$DISP_OLD" "$DISP_NEW" "$DISP_OLD"
  rebuild_aux; echo "old kexts back. Reboot." ;;
fastboot)
  [ -f "$CFG" ] || { echo "$CFG not found (OCBOOT mounted?)" >&2; exit 1; }
  mkdir -p "$U/hackintosh/backups/boot-logo-20261217"; cp "$CFG" "$U/hackintosh/backups/boot-logo-20261217/config-OCXE-$(date +%Y%m%d-%H%M%S).plist"
  case "${2:-}" in
    1) c=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx); [ "$c" = "$CORE_NEW" ] || [ "$c" = "$CORE2" ] || [ "$c" = "$CORE3" ] || [ "$c" = "$CORE4" ] || [ "$c" = "$CORE5" ] || [ "$c" = "$CORE6" ] || { echo "run 'sudo bash $0 kexts' first" >&2; exit 1; }
       bootargs add "xegfxfastboot=$2" ;;
    3|7) c=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx); [ "$c" = "$CORE3" ] || [ "$c" = "$CORE4" ] || [ "$c" = "$CORE5" ] || [ "$c" = "$CORE6" ] || { echo "bit 1 needs core ${CORE3:0:8}: 'sudo bash $0 core3' first (efc001e2/1d826838 stall 10-30 s)" >&2; exit 1; }
       bootargs add "xegfxfastboot=$2" ;;
    off|0) bootargs del xegfxfastboot ;;
    *) echo "fastboot 1|3|7|off" >&2; exit 1 ;;
  esac
  bootargs show; [ -x "$OCV" ] && "$OCV" "$CFG" | tail -1 || true ;;
*) sed -n 2,27p "$0"; exit 1 ;;
esac
