#!/bin/bash
# core19c = XeGfx 0.0.55 (debug.xegfx_dc, debug.xegfx_psr_info, xgPsrFlush PSR1 frontbuffer hook, no-MEI GSC log demotion)
#         + XeGfxAccel 0.1.30 (reports pipe A CPU-copy frames to the core PSR code), installed together in ONE boot.
#   sudo bash install-core19c.sh install    from core19 (6e6b31a6) OR core19b (383a1df0) + accel 0.1.29: swap both kexts,
#                                           rebuild Aux KC to /private/tmp, replace the live Aux KC only if kmutil inspect shows the expected set
#   sudo bash install-core19c.sh rollback   put back the saved XeGfx (core19/core19b) and the saved accel 0.1.29, rebuild Aux KC (same check)
#   bash install-core19c.sh status          (no sudo)
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
LE=/Library/Extensions; AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc; SAVE=/var/db/hp-gpu-core19c
CORE19C=$(awk '/^[0-9a-f]+  XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/core19c/SHA256SUMS")
ACCEL30=$(awk '/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/{print $1}' "$HERE/core19c/SHA256SUMS")
CORE19B=$(awk '/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/core19b/SHA256SUMS")
CORE19=$(awk '/core19\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/{print $1}' "$HERE/SHA256SUMS")
ACCEL29=28be179c0b015712dd79a2e241d3fcccc11754cfa93649e4c1a46ef1bcc783cb
[ "${CORE19:0:8}" = 6e6b31a6 ] && [ "${CORE19B:0:8}" = 383a1df0 ] && [ "${CORE19C:0:8}" = fe9c28b2 ] && [ "${ACCEL30:0:8}" = 60a44b04 ] || { echo "sha table mismatch (core19 6e6b31a6 / core19b 383a1df0 / core19c fe9c28b2 / accel 60a44b04)" >&2; exit 1; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
name() { case "$1" in "$CORE19C") echo core19c;; "$CORE19B") echo core19b;; "$CORE19") echo core19;; *) echo other;; esac; }
cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx); curA=$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel)
if [ "${1:-}" = status ]; then
  echo "installed core: ${cur:0:8} ($(name "$cur")); accel: ${curA:0:8} ($( [ "$curA" = "$ACCEL30" ] && echo 0.1.30 || { [ "$curA" = "$ACCEL29" ] && echo 0.1.29 || echo other; } ))"
  b=$(sysctl -n debug.xegfx_build 2>/dev/null) && echo "loaded: $b" || echo "loaded: debug.xegfx_build absent"
  p=$(sysctl -n debug.xegfx_psr 2>/dev/null) && echo "debug.xegfx_psr: $p" || echo "debug.xegfx_psr: absent (display not adopted)"
  sysctl -n debug.xegfx_psr_info 2>/dev/null || echo "debug.xegfx_psr_info: absent (not core19c)"
  sysctl -n debug.xegfx_dc 2>/dev/null || echo "debug.xegfx_dc: absent (not core19c)"
  exit 0
fi
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }
# the new Aux KC must hold exactly the expected set before it replaces the live one
check_kc() {  # $1 = XeGfx version, $2 = XeGfxAccel version
  local out; out=$(kmutil inspect -a x86_64 -A /private/tmp/AuxKC.new 2>&1) || { echo "$out" >&2; echo "kmutil inspect failed: live Aux KC untouched" >&2; return 1; }
  local pair id v
  for pair in "org.watchthelight.XeGfx $1" "org.watchthelight.XeGfxDisplay 0.7.13" "org.watchthelight.XeGfxAccel $2" "org.voodoo.driver.VoodooHDA 3.7.5d"; do
    id=${pair% *}; v=${pair#* }
    printf '%s\n' "$out" | grep -E "(^|[^A-Za-z0-9.])${id//./\\.}([^A-Za-z0-9]|$)" | grep -qF "$v" || { echo "new Aux KC lacks $id $v: NOT installed (live Aux KC untouched)" >&2; return 1; }
  done
  echo "new Aux KC verified: XeGfx $1, XeGfxDisplay 0.7.13, XeGfxAccel $2, VoodooHDA 3.7.5d2|d4"
}
rebuild_aux() {  # $1 = XeGfx version, $2 = XeGfxAccel version
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  check_kc "$1" "$2" || exit 1
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"; echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
put() {  # $1 = source kext, $2 = kext name
  rm -rf "$LE/$2"; ditto --noextattr "$1" "$LE/$2"; chown -R root:wheel "$LE/$2"; chmod -R go-w "$LE/$2"
}
case "${1:-}" in
install)
  [ "$(sha "$HERE/core19c/XeGfx.kext/Contents/MacOS/XeGfx")" = "$CORE19C" ] || { echo "staged core19c sha mismatch" >&2; exit 1; }
  [ "$(sha "$HERE/core19c/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel")" = "$ACCEL30" ] || { echo "staged accel 0.1.30 sha mismatch" >&2; exit 1; }
  [ "$cur" = "$CORE19" ] || [ "$cur" = "$CORE19B" ] || { echo "installed core is ${cur:0:8}, expected core19 6e6b31a6 or core19b 383a1df0" >&2; exit 1; }
  [ "$curA" = "$ACCEL29" ] || { echo "installed accel is ${curA:0:8}, expected 0.1.29 28be179c" >&2; exit 1; }
  [ -d "$LE/VoodooHDA.kext" ] || { echo "$LE/VoodooHDA.kext missing: the rebuilt Aux KC would lose audio" >&2; exit 1; }
  mkdir -p "$SAVE"
  [ -d "$SAVE/XeGfx-${cur:0:8}.kext" ] || ditto --noextattr "$LE/XeGfx.kext" "$SAVE/XeGfx-${cur:0:8}.kext"
  [ -d "$SAVE/XeGfxAccel-${curA:0:8}.kext" ] || ditto --noextattr "$LE/XeGfxAccel.kext" "$SAVE/XeGfxAccel-${curA:0:8}.kext"
  echo "$cur" > "$SAVE/previous-core.sha"
  put "$HERE/core19c/XeGfx.kext" XeGfx.kext; put "$HERE/core19c/XeGfxAccel.kext" XeGfxAccel.kext
  rebuild_aux 0.0.55 0.1.30 ;;
rollback)
  prev=$(cat "$SAVE/previous-core.sha" 2>/dev/null || true)
  [ "$prev" = "$CORE19B" ] || [ "$prev" = "$CORE19" ] || { echo "no recorded previous core in $SAVE" >&2; exit 1; }
  K="$SAVE/XeGfx-${prev:0:8}.kext"; A="$SAVE/XeGfxAccel-${ACCEL29:0:8}.kext"
  [ "$(sha "$K/Contents/MacOS/XeGfx")" = "$prev" ] || { echo "no saved core copy at $K" >&2; exit 1; }
  [ "$(sha "$A/Contents/MacOS/XeGfxAccel")" = "$ACCEL29" ] || { echo "no saved accel 0.1.29 copy at $A" >&2; exit 1; }
  put "$K" XeGfx.kext; put "$A" XeGfxAccel.kext
  if [ "$prev" = "$CORE19B" ]; then rebuild_aux 0.0.54 0.1.29; else rebuild_aux 0.0.53 0.1.29; fi ;;
*) echo "usage: sudo bash $0 install|rollback ; bash $0 status"; exit 2 ;;
esac
echo "installed core: $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8), accel: $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8). Reboot to load."
