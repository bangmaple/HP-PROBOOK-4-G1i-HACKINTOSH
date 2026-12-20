# core19b (0.0.54) = core19 (6e6b31a6) + patch 69: registers sysctl__debug_xegfx_psr (core19 defined debug.xegfx_psr but never added it to gOids).
#   sudo bash install-core19b.sh install    swap core19 -> core19b, rebuild Aux KC to /private/tmp, replace live Aux KC only if kmutil inspect shows the expected set
#   sudo bash install-core19b.sh rollback   put core19 back, rebuild Aux KC (same check, core19 = XeGfx 0.0.53)
#   bash install-core19b.sh status          (no sudo)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core19b
CORE19B=$(awk '/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/core19b/SHA256SUMS")
CORE19=$(awk '/core19\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
[ "${CORE19:0:8}" = 6e6b31a6 ] || { echo "core19 sha in SHA256SUMS is not 6e6b31a6" >&2; exit 1; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($( [ "$cur" = "$CORE19B" ] && echo core19b || { [ "$cur" = "$CORE19" ] && echo core19 || echo other; } ))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: debug.xegfx_build absent"
  p=$(sysctl -n debug.xegfx_psr 2>/dev/null) && echo "debug.xegfx_psr: $p" || echo "debug.xegfx_psr: absent (not core19b, or display not adopted)"
  exit 0
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
# the new Aux KC must hold exactly the current installed set before it replaces the live one
check_kc() {  # $1 = expected XeGfx version
  local out; out=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.new 2>&1) || { echo "$out" >&2; echo "kmutil inspect failed: live Aux KC untouched" >&2; return 1; }
  local pair id v want=$1
  for pair in "org.watchthelight.XeGfx $want" "org.watchthelight.XeGfxDisplay 0.7.13" "org.watchthelight.XeGfxAccel 0.1.29" "org.voodoo.driver.VoodooHDA 3.7.5d2"; do
    id=${pair% *}; v=${pair#* }
    printf '%s\n' "$out" | grep -E "(^|[^A-Za-z0-9.])${id//./\\.}([^A-Za-z0-9]|$)" | grep -qF "$v" || { echo "new Aux KC lacks $id $v: NOT installed (live Aux KC untouched)" >&2; return 1; }
  done
  echo "new Aux KC verified: XeGfx $XV, XeGfxDisplay 0.7.13, XeGfxAccel 0.1.29, VoodooHDA 3.7.5d2"
}
rebuild_aux() {  # $1 = expected XeGfx version
  XV=$1; rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  check_kc "$XV" || exit 1
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
put() { rm -rf "$LE/XeGfx.kext"; ditto --noextattr "$1" "$LE/XeGfx.kext"; chown -R root:wheel "$LE/XeGfx.kext"; chmod -R go-w "$LE/XeGfx.kext"; }
case "${1:-}" in
install)
  [ -n "$CORE19B" ] && [ "$(sha "$HERE/core19b/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE19B" ] || { echo "staged core19b sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE19" ] || { echo "installed core is ${cur:0:8}, expected core19 6e6b31a6 only" >&2; exit 1; }
  [ -d "$LE/VoodooHDA.kext" ] || { echo "$LE/VoodooHDA.kext missing: the rebuilt Aux KC would lose audio" >&2; exit 1; }
  mkdir -p "$SAVE"; [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  put "$HERE/core19b/XeGfx.kext"; rebuild_aux 0.0.54 ;;
rollback)
  K="$SAVE/XeGfx-6e6b31a6.kext"
  [ "$(sha "$K/Contents/MacOS/XeGfx")" = "$CORE19" ] || { echo "no core19 copy at $K" >&2; exit 1; }
  put "$K"; rebuild_aux 0.0.53 ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8). Reboot to load."
