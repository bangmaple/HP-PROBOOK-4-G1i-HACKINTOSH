#!/bin/bash
# sleep-blank-20261217: panel backlight dark at once on Apple menu > Sleep / display off.  ONE change per boot.
#   bash      install-sleep-blank.sh status        read-only: installed kexts, flag, last sleeps (sleep reason, B3/B1 lines)
#   sudo bash install-sleep-blank.sh kexts         core9 3f5d9820 (core7 + RC6 55 + backlight-dark 56) + XeGfxDisplay 0.7.5 a2df8e78
#                                                  -> /L/E + Aux KC (B3 on by default; RC6 needs xegfxs2idlerc6=1, see sleep-deep-review)
#   bash      install-sleep-blank.sh off|on        boot-arg xegfxslpblank=0 in OCXE config.plist (off = kill switch; on removes it)
#   sudo bash install-sleep-blank.sh kexts-back    core7 fd237f57 + XeGfxDisplay 0.7.4 1069dd38 back
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is never touched.  Previous kexts kept in /var/db/hp-sleep-blank/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-sleep-blank
CORE_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  core9\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
# superseded single-patch core8 builds: never installed by this kit; replaced by core9 if found installed
CORE8_BL=5394b283342c130946d661c6ebde24ee2b913d30490e0faae3ec964c6961ef61
CORE8_RC6=5a2e48a931a91036d8015c38cdb929349e3fca251e6bd653907cca49cd074d80
DISP_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  display-sleepblank\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")
CORE_OLD=fd237f578c3edf01ceccc639417d4c61b60b9c013eb80a8474b465c2506ee841
DISP_OLD=1069dd384bf08efa9cef58f09484e1f68e66d284dff63580e6278b8417ee5361
U=$HOME; [ -n "${SUDO_USER:-}" ] && U=$(eval echo "~$SUDO_USER")
CORE_OLD_STAGED=$U/hackintosh/usb/tc-cold-20261217/core7/XeGfx.kext
DISP_OLD_STAGED=$U/hackintosh/usb/backlight-boot-20261217/display-backlight/XeGfxDisplay.kext
EFI=${SB_EFI:-/Volumes/OCBOOT/EFI}; CFG="$EFI/OCXE/config.plist"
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
swap() {  # $1 bundle, $2 source kext, $3 expected sha, $4 $5 [$6 $7] shas allowed installed now
  local dst=$LE/$1.kext bin=Contents/MacOS/$1 cur
  [ "$(sha "$2/$bin")" = "$3" ] || { echo "source $2 is not ${3:0:8}" >&2; exit 1; }
  [ "$3" != "$CORE8_BL" ] && [ "$3" != "$CORE8_RC6" ] || { echo "${3:0:8} is a superseded core8: use core9" >&2; exit 1; }
  cur=$(sha "$dst/$bin")
  [ "$cur" = "$4" ] || [ "$cur" = "$5" ] || [ "$cur" = "${6:-x}" ] || [ "$cur" = "${7:-x}" ] || { echo "installed $1 is ${cur:0:8}, not ${4:0:8} / ${5:0:8}: refusing (rebase on it)" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/$1-${cur:0:8}.kext" ] || ditto --noextattr "$dst" "$SAVE/$1-${cur:0:8}.kext"
  rm -rf "$dst"; ditto --noextattr "$2" "$dst"; chown -R root:wheel "$dst"; chmod -R go-w "$dst"
}
bootargs() {  # <add|del|show> [token]
  /usr/bin/python3 -I - "$CFG" "$@" <<'PY'
import plistlib, sys
cfg, op = sys.argv[1], sys.argv[2]; tok = sys.argv[3] if len(sys.argv) > 3 else ""
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
p = plistlib.load(open(cfg, "rb")); ba = p["NVRAM"]["Add"][G]["boot-args"]; args = ba.split()
if op == "show":
    print("OCXE boot-args %d bytes; %s" % (len(ba.encode()), " ".join(a for a in args if a.startswith("xegfxslpblank")) or "xegfxslpblank not set (B3 on)")); sys.exit(0)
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
  echo "installed core:    $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8)  (new ${CORE_NEW:0:8}, old ${CORE_OLD:0:8})"
  echo "installed display: $(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | cut -c1-8)  (new ${DISP_NEW:0:8}, old ${DISP_OLD:0:8})"
  [ -f "$CFG" ] && bootargs show || true
  /usr/bin/log show --last 2h --predicate 'process == "kernel" AND (eventMessage CONTAINS "sleep reason" OR eventMessage CONTAINS "B3" OR eventMessage CONTAINS "B1 backlight" OR eventMessage CONTAINS "pm: suspended" OR eventMessage CONTAINS "PMRD: System Sleep" OR eventMessage CONTAINS "PMRD: System Wake")' \
    --style compact 2>/dev/null | grep -v '^Timestamp' | tail -40 | awk '{ t = $2; $1 = $2 = $3 = $4 = ""; print t $0 }' | cut -c1-200 ;;
kexts) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap XeGfx "$HERE/core9/XeGfx.kext" "$CORE_NEW" "$CORE_OLD" "$CORE_NEW" "$CORE8_BL" "$CORE8_RC6"
  swap XeGfxDisplay "$HERE/display-sleepblank/XeGfxDisplay.kext" "$DISP_NEW" "$DISP_OLD" "$DISP_NEW"
  rebuild_aux; echo "installed. Reboot to OCXE." ;;
kexts-back) need_root
  c="$SAVE/XeGfx-${CORE_OLD:0:8}.kext"; [ -d "$c" ] || c="$CORE_OLD_STAGED"
  d="$SAVE/XeGfxDisplay-${DISP_OLD:0:8}.kext"; [ -d "$d" ] || d="$DISP_OLD_STAGED"
  swap XeGfx "$c" "$CORE_OLD" "$CORE_NEW" "$CORE_OLD" "$CORE8_BL" "$CORE8_RC6"
  swap XeGfxDisplay "$d" "$DISP_OLD" "$DISP_NEW" "$DISP_OLD"
  rebuild_aux; echo "old kexts back. Reboot." ;;
off|on)
  [ -f "$CFG" ] || { echo "$CFG not found (OCBOOT mounted?)" >&2; exit 1; }
  mkdir -p "$U/hackintosh/backups/sleep-blank-20261217"; cp "$CFG" "$U/hackintosh/backups/sleep-blank-20261217/config-OCXE-$(date +%Y%m%d-%H%M%S).plist"
  if [ "$1" = off ]; then bootargs add xegfxslpblank=0; else bootargs del xegfxslpblank; fi
  bootargs show; [ -x "$OCV" ] && "$OCV" "$CFG" | tail -1 || true ;;
*) sed -n 2,9p "$0"; exit 1 ;;
esac
