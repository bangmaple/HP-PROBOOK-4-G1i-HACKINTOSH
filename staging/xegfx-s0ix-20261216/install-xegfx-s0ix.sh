#!/bin/bash
# xegfx-s0ix-20261216: iGPU 00:02.0 D3hot at S0ix sleep.  ONE change per boot.
#   bash      install-xegfx-s0ix.sh status        read-only: installed core, flag, XeGfxPM (late pmcsr/dc/pw2/dmc), 00:02.0 at sleep
#   sudo bash install-xegfx-s0ix.sh core          XeGfx core 37fa7684 (= core-x6b b46429e3 + patch 44) -> /L/E + Aux KC
#   sudo bash install-xegfx-s0ix.sh core45        XeGfx core e5148648 (= 37fa7684 + patch 45) -> /L/E + Aux KC
#   sudo bash install-xegfx-s0ix.sh core-back     core-x6b b46429e3 back -> /L/E + Aux KC
#   bash      install-xegfx-s0ix.sh pcipm on|3|off  boot-arg xegfxpcipm=1 (on) or =3 (also audio PW_2 release, needs core45)
#                                                 in OCXE config.plist (NVRAM Add boot-args; no sudo)
# Patch 44 with the flag off only adds the read-back after suspend_late (no behaviour change).  The flag turns on
# IOPCIFamily's D3hot for 00:02.0 during system sleep only.  Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is
# never touched.  The previous core is kept in /var/db/hp-xegfx-s0ix/ and in usb/extdisp-extend-20261215/core-x6b.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; DST=$LE/XeGfx.kext
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-xegfx-s0ix
NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-s0ix\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
NEW45=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-s0ix45\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
OLD=b46429e3e5eb97328129393120aad692ca201b7228929eb9f5fa8eed2cf7385f
OLD_STAGED=$HOME/hackintosh/usb/extdisp-extend-20261215/core-x6b/XeGfx.kext
[ -n "${SUDO_USER:-}" ] && OLD_STAGED=$(eval echo "~$SUDO_USER")/hackintosh/usb/extdisp-extend-20261215/core-x6b/XeGfx.kext
EFI=${XS_EFI:-/Volumes/OCBOOT/EFI}; CFG="$EFI/OCXE/config.plist"
OCV=$HOME/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate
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
swap_core() {  # $1 = kext dir, $2 = expected sha
  [ "$(sha "$1/Contents/MacOS/XeGfx")" = "$2" ] || { echo "source $1 is not $2" >&2; exit 1; }
  cur=$(sha $DST/Contents/MacOS/XeGfx)
  case "$cur" in "$OLD"|"$NEW"|"$NEW45") ;; *) echo "installed core is $cur, not core-x6b / core-s0ix / core-s0ix45: refusing" >&2; exit 1;; esac
  mkdir -p "$SAVE"
  [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$DST" "$SAVE/XeGfx-${cur:0:8}.kext"
  rm -rf "$DST"; ditto --noextattr "$1" "$DST"; chown -R root:wheel "$DST"; chmod -R go-w "$DST"
  rebuild_aux
  [ "$(sha $DST/Contents/MacOS/XeGfx)" = "$2" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core ${2:0:8} installed (previous saved in $SAVE). Reboot."
}
bootargs() {  # <add|del|show> [token]: OCXE NVRAM Add 7C436110-... boot-args only
  /usr/bin/python3 -I - "$CFG" "$@" <<'PY'
import plistlib, sys
cfg, op = sys.argv[1], sys.argv[2]; tok = sys.argv[3] if len(sys.argv) > 3 else ""
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
p = plistlib.load(open(cfg, "rb")); ba = p["NVRAM"]["Add"][G]["boot-args"]; args = ba.split()
if op == "show":
    print("OCXE boot-args %d bytes; xegfx pm: %s" % (len(ba.encode()), " ".join(a for a in args if a.startswith("xegfxp")) or "none")); sys.exit(0)
key = tok.split("=")[0]; n = len(args)
args = [a for a in args if a.split("=")[0] != key]
if op == "add": args.append(tok)
elif len(args) == n: print("not there: %s" % tok); sys.exit(0)
new = " ".join(args)
if len(new.encode()) > 1000: sys.exit("boot-args would be %d bytes (kernel truncates at 1023): stop" % len(new.encode()))
p["NVRAM"]["Add"][G]["boot-args"] = new; plistlib.dump(p, open(cfg, "wb"))
print("%s %s: boot-args now %d bytes" % (op, tok, len(new.encode())))
PY
}
case "${1:-status}" in
status)
  echo "installed core: $(sha $DST/Contents/MacOS/XeGfx | cut -c1-8)  (core-s0ix45 ${NEW45:0:8}, core-s0ix ${NEW:0:8}, core-x6b ${OLD:0:8})"
  echo "running boot-args: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^xegfxp' | tr '\n' ' ')"
  [ -f "$CFG" ] && bootargs show || true
  ioreg -l -w0 | grep -E '"XeGfxPM"' | head -1
  ioreg -r -c S0ixStandby -w0 -d1 | grep -oE '"00:02\.0 [^"]*"' | head -2 ;;
core) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap_core "$HERE/core-s0ix/XeGfx.kext" "$NEW" ;;
core45) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap_core "$HERE/core-s0ix45/XeGfx.kext" "$NEW45" ;;
core-back) need_root
  src="$SAVE/XeGfx-${OLD:0:8}.kext"; [ -d "$src" ] || src="$OLD_STAGED"
  swap_core "$src" "$OLD" ;;
pcipm)
  [ -f "$CFG" ] || { echo "$CFG not found (OCBOOT mounted?)" >&2; exit 1; }
  cur=$(sha $DST/Contents/MacOS/XeGfx)
  case "${2:-}" in
    on) op=add; tok=xegfxpcipm=1; [ "$cur" = "$NEW" ] || [ "$cur" = "$NEW45" ] || { echo "install core or core45 first (core-x6b ignores the flag)" >&2; exit 1; } ;;
    3)  op=add; tok=xegfxpcipm=3; [ "$cur" = "$NEW45" ] || { echo "install core45 first (37fa7684 ignores bit 1)" >&2; exit 1; } ;;
    off) op=del; tok=xegfxpcipm=1 ;;
    *) echo "pcipm on|3|off" >&2; exit 1;; esac
  mkdir -p "$HOME/hackintosh/backups/xegfx-s0ix-20261216"; cp "$CFG" "$HOME/hackintosh/backups/xegfx-s0ix-20261216/config-OCXE-$(date +%Y%m%d-%H%M%S).plist"
  bootargs $op $tok; bootargs show
  [ -x "$OCV" ] && "$OCV" "$CFG" | tail -1 || true ;;
*) sed -n 2,9p "$0"; exit 1 ;;
esac
