#!/bin/bash
# Hardware video decode (Fromnowon 0030-0033 port) for the HP ProBook 4 G1i / Arc 140T.
#   sudo bash install-video.sh core        XeGfx core (combined: media GT1 + HuC/GSC fw + HDMI mirror X1, both gated off), Aux KC rebuild
#   sudo bash install-video.sh userland    VT decoder + FFmpeg libs into /Library/GPUBundles/xemtl (video/userland)
#   sudo bash install-video.sh gate once   NVRAM xegfx-media-gt=1: bring GT1 up on the NEXT boot only (kernel rewrites 2)
#   sudo bash install-video.sh gate on     xegfx-media-gt=3: GT1 on every boot (only after a good 'once' boot)
#   sudo bash install-video.sh gate off    delete xegfx-media-gt (GT1 skipped = today's behaviour)
#   sudo bash install-video.sh --off       gate off + remove userland + restore the previous core + Aux KC
#   bash install-video.sh status           read-only state
# Installed XeMTLDriver (0033) and ANV (0031) already carry the userland halves; nothing else is replaced.
# Order: core -> reboot (gate unset: must behave exactly like today) -> userland -> gate once -> reboot -> test -> gate on.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
V="$HERE/video"
DST=/Library/Extensions/XeGfx.kext
SAVE=/var/db/hp-xegfx-video
GB=/Library/GPUBundles/xemtl
LIBS="libintelxeav1dec.dylib libavcodec.63.dylib libavutil.61.dylib"
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
case "${1:-status}" in
core)
  need_root
  NEW="$V/core/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
  grep -aq 'power-down request outside system sleep' "$B" || { echo "not the xg_pm v2 build" >&2; exit 1; }
  otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time || { echo "lacks the panic fix" >&2; exit 1; }
  grep -aq 'XeGfx M1: media GT gate' "$B" || { echo "not the media GT build" >&2; exit 1; }
  for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do
    [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
  [ -d "$SAVE/XeGfx.kext" ] || { mkdir -p "$SAVE"; ditto --noextattr "$DST" "$SAVE/XeGfx.kext"; echo "saved current core to $SAVE"; }
  rm -rf "$DST"; ditto --noextattr "$NEW" "$DST"; chown -R root:wheel "$DST"; chmod -R go-w "$DST"
  rebuild_aux
  grep -aq 'family wake work' /Library/Extensions/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay && echo "XeGfxDisplay fbwake still in place."
  echo "Core installed (GT1 stays off until 'gate once'). Reboot." ;;
userland)
  need_root
  for f in $LIBS; do [ -f "$V/userland/$f" ] || { echo "missing $f" >&2; exit 1; }; done
  for f in $LIBS; do install -o root -g wheel -m 755 "$V/userland/$f" "$GB/$f"; done
  echo "Installed $LIBS into $GB (XeMTL registers them only when XeGfxGt gts>=2 and wedged==0)." ;;
gate)
  need_root
  case "${2:-}" in
    once) nvram xegfx-media-gt=%01%00%00%00 ;;
    on)   nvram xegfx-media-gt=%03%00%00%00 ;;
    off)  nvram -d xegfx-media-gt || true ;;
    *) echo "gate once|on|off" >&2; exit 1 ;;
  esac
  nvram xegfx-media-gt 2>/dev/null || echo "xegfx-media-gt unset" ;;
--off)
  need_root
  nvram -d xegfx-media-gt 2>/dev/null || true
  for f in $LIBS; do rm -f "$GB/$f"; done
  if [ -d "$SAVE/XeGfx.kext" ]; then
    rm -rf "$DST"; ditto --noextattr "$SAVE/XeGfx.kext" "$DST"; chown -R root:wheel "$DST"; rebuild_aux
    echo "Previous core restored from $SAVE."
  fi
  echo "Video decode removed. Reboot." ;;
status)
  echo "nvram xegfx-media-gt: $(nvram xegfx-media-gt 2>/dev/null | awk '{print $2}' || true)"
  ioreg -l -w0 -r -c XeGfxResident | grep -o '"XeGfxGt" = {[^}]*}' || echo "no XeGfxGt"
  for f in $LIBS; do ls -l "$GB/$f" 2>/dev/null || echo "absent: $GB/$f"; done
  ls -l "$DST/Contents/Resources" ;;
*) sed -n 2,11p "$0"; exit 1 ;;
esac
