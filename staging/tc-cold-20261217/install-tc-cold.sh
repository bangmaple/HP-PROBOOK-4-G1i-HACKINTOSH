#!/bin/bash
# tc-cold-20261217: Type-C (TCSS) port state at S0ix sleep.  ONE change per boot.
#   bash      install-tc-cold.sh status        read-only: installed core, flags, the last sleeps' "XEGFX: pm: tc" lines
#   sudo bash install-tc-cold.sh core          core7 fd237f57 (= core6 7b0a6965 + patch 54) -> /L/E + Aux KC
#                                              logging is on by default (read-only); xegfxtclog=0 turns it off
#   bash      install-tc-cold.sh tcrel on|off  boot-arg xegfxtcrel=1 in OCXE config.plist (no sudo): clear leftover TCSS
#                                              power requests on idle TC ports before suspend_late, restore at resume
#   sudo bash install-tc-cold.sh core-back     core6 7b0a6965 back
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc is never touched.  Previous core kept in /var/db/hp-tc-cold/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; DST=$LE/XeGfx.kext
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-tc-cold
NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  core7\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
OLD=7b0a69659e5ab8551c3a55d60b25b2395bb66ee4eee2048ef2a56a0ac8c72bda
U=$HOME; [ -n "${SUDO_USER:-}" ] && U=$(eval echo "~$SUDO_USER")
OLD_STAGED=$U/hackintosh/usb/boot-logo-20261217/core-fastboot6/XeGfx.kext
EFI=${TC_EFI:-/Volumes/OCBOOT/EFI}; CFG="$EFI/OCXE/config.plist"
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
swap_core() {  # $1 kext, $2 expected sha
  [ "$(sha "$1/Contents/MacOS/XeGfx")" = "$2" ] || { echo "source $1 is not ${2:0:8}" >&2; exit 1; }
  cur=$(sha $DST/Contents/MacOS/XeGfx)
  [ "$cur" = "$OLD" ] || [ "$cur" = "$NEW" ] || { echo "installed core is ${cur:0:8}, not core6 ${OLD:0:8} / core7 ${NEW:0:8}: refusing (rebase patch 54 on it)" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$DST" "$SAVE/XeGfx-${cur:0:8}.kext"
  rm -rf "$DST"; ditto --noextattr "$1" "$DST"; chown -R root:wheel "$DST"; chmod -R go-w "$DST"
  rebuild_aux
  [ "$(sha $DST/Contents/MacOS/XeGfx)" = "$2" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core ${2:0:8} installed. Reboot to OCXE."
}
bootargs() {  # <add|del|show> [token]: OCXE NVRAM Add boot-args only
  /usr/bin/python3 -I - "$CFG" "$@" <<'PY'
import plistlib, sys
cfg, op = sys.argv[1], sys.argv[2]; tok = sys.argv[3] if len(sys.argv) > 3 else ""
G = "7C436110-AB2A-4BBB-A880-FE41995C9F82"
p = plistlib.load(open(cfg, "rb")); ba = p["NVRAM"]["Add"][G]["boot-args"]; args = ba.split()
if op == "show":
    print("OCXE boot-args %d bytes; %s" % (len(ba.encode()), " ".join(a for a in args if a.startswith("xegfxtc")) or "xegfxtc* not set")); sys.exit(0)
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
  echo "installed core: $(sha $DST/Contents/MacOS/XeGfx | cut -c1-8)  (core7 ${NEW:0:8}, core6 ${OLD:0:8})"
  echo "running boot-args: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^xegfxtc' | tr '\n' ' ' || true)"
  [ -f "$CFG" ] && bootargs show || true
  /usr/bin/log show --last 12h --predicate 'process == "kernel" AND eventMessage CONTAINS "XEGFX: pm: tc"' --style compact 2>/dev/null \
    | grep -v '^Timestamp' | tail -6 | awk '{ t = $1 " " $2; $1 = $2 = $3 = $4 = $5 = ""; print t $0 }' ;;
core) need_root; (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch" >&2; exit 1; }
  swap_core "$HERE/core7/XeGfx.kext" "$NEW" ;;
core-back) need_root
  src="$SAVE/XeGfx-${OLD:0:8}.kext"; [ -d "$src" ] || src="$OLD_STAGED"
  swap_core "$src" "$OLD" ;;
tcrel)
  [ -f "$CFG" ] || { echo "$CFG not found (OCBOOT mounted?)" >&2; exit 1; }
  case "${2:-}" in
    on) [ "$(sha $DST/Contents/MacOS/XeGfx)" = "$NEW" ] || { echo "install core7 first" >&2; exit 1; }; op=add; tok=xegfxtcrel=1 ;;
    off) op=del; tok=xegfxtcrel=1 ;;
    *) echo "tcrel on|off" >&2; exit 1 ;;
  esac
  mkdir -p "$U/hackintosh/backups/tc-cold-20261217"; cp "$CFG" "$U/hackintosh/backups/tc-cold-20261217/config-OCXE-$(date +%Y%m%d-%H%M%S).plist"
  bootargs $op $tok; bootargs show
  [ -x "$OCV" ] && "$OCV" "$CFG" | tail -1 || true ;;
*) sed -n 2,9p "$0"; exit 1 ;;
esac
