#!/bin/bash
# System-wide (out-of-process) IntelXe VideoToolbox decode, on top of install-video.sh (Fromnowon 0030-0033 port).
#   sudo bash install-video-system.sh core        XeGfx core = combined core (media GT1 + HDMI mirror) + V2 VT nub, Aux KC rebuild
#   sudo bash install-video-system.sh userland    system build of libintelxeav1dec.dylib (+ VTDecoderXPCService AVD takeover)
#                                                 and the root-owned flag /Library/GPUBundles/xemtl/enable-vt-oop
#   sudo bash install-video-system.sh gate on     NVRAM xegfx-vt-oop=1: publish the "IntelAccelerator" VT nub on the next boots
#   sudo bash install-video-system.sh gate off    delete xegfx-vt-oop (no nub: Safari & co. back to Apple's software decoders)
#   sudo bash install-video-system.sh flag off    remove enable-vt-oop only: new VTDecoderXPCService instances stop the takeover
#   sudo bash install-video-system.sh --off       gate off + flag off + original decoder library + previous core + Aux KC
#   bash install-video-system.sh status           read-only state (no sudo)
# Every switch is off by default: with the core installed and xegfx-vt-oop unset the system behaves like install-video.sh.
# Order (each arrow a reboot where marked):
#   1 install-video-system.sh core (instead of install-video.sh core) -> reboot, check normal boot
#   2 install-video.sh userland; install-video.sh gate once -> reboot -> test in-process decode (vtcheck2, QuickTime,
#     Chrome); then install-video.sh gate on
#   3 install-video-system.sh userland; install-video-system.sh gate on -> reboot -> test out-of-process (vtoopcheck,
#     Safari). The nub needs xegfx-media-gt=3 (on) in the same boot, so do step 3 only after a good step 2.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
VS="$HERE/video-system"; V="$HERE/video"
DST=/Library/Extensions/XeGfx.kext
SAVE=/var/db/hp-xegfx-video-system
GB=/Library/GPUBundles/xemtl
LIB=libintelxeav1dec.dylib
FLAG=$GB/enable-vt-oop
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
  NEW="$VS/core/XeGfx.kext"; B="$NEW/Contents/MacOS/XeGfx"
  grep -aq 'power-down request outside system sleep' "$B" || { echo "not the xg_pm v2 build" >&2; exit 1; }
  otool -tV -p __callout_stop_safe "$B" | sed -n 3,60p | grep -q mach_absolute_time || { echo "lacks the panic fix" >&2; exit 1; }
  grep -aq 'XeGfx M1: media GT gate' "$B" || { echo "not the media GT build" >&2; exit 1; }
  grep -aq 'X1 mirror' "$B" || { echo "not the combined (HDMI mirror) build" >&2; exit 1; }
  grep -aq 'XeGfx V2: VT nub' "$B" || { echo "not the V2 VT nub build" >&2; exit 1; }
  for f in mtl_guc_70.bin mtl_huc_gsc.bin mtl_gsc_1.bin LICENSE.i915; do
    [ -f "$NEW/Contents/Resources/$f" ] || { echo "missing $f" >&2; exit 1; }; done
  [ -d "$SAVE/XeGfx.kext" ] || { mkdir -p "$SAVE"; ditto --noextattr "$DST" "$SAVE/XeGfx.kext"; echo "saved current core to $SAVE"; }
  rm -rf "$DST"; ditto --noextattr "$NEW" "$DST"; chown -R root:wheel "$DST"; chmod -R go-w "$DST"
  rebuild_aux
  echo "Core installed (VT nub stays off until 'gate on'; GT1 until install-video.sh gate). Reboot." ;;
userland)
  need_root
  for f in libavcodec.63.dylib libavutil.61.dylib; do
    [ -f "$GB/$f" ] || { echo "$GB/$f missing: run install-video.sh userland first" >&2; exit 1; }; done
  nm -gU "$VS/userland/$LIB" | grep -q _XeVTOOP_HookSelfTest || { echo "staged $LIB is not the system build" >&2; exit 1; }
  mkdir -p "$SAVE"
  if [ -f "$GB/$LIB" ] && ! nm -gU "$GB/$LIB" | grep -q _XeVTOOP_HookSelfTest && [ ! -f "$SAVE/$LIB.orig" ]; then
    cp -p "$GB/$LIB" "$SAVE/$LIB.orig"; echo "saved installed $LIB to $SAVE/$LIB.orig"; fi
  install -o root -g wheel -m 755 "$VS/userland/$LIB" "$GB/$LIB"
  install -o root -g wheel -m 644 /dev/null "$FLAG"
  echo "Installed the system $LIB and $FLAG. Takes effect in new VTDecoderXPCService instances (quit the player/browser," \
       "or: killall VTDecoderXPCService as your user) once the VT nub is up (gate on + reboot)." ;;
gate)
  need_root
  case "${2:-}" in
    on)  nvram xegfx-vt-oop=%01%00%00%00 ;;
    off) nvram -d xegfx-vt-oop || true ;;
    *) echo "gate on|off" >&2; exit 1 ;;
  esac
  nvram xegfx-vt-oop 2>/dev/null || echo "xegfx-vt-oop unset"
  echo "Reboot for the kernel side to follow." ;;
flag)
  need_root
  case "${2:-}" in
    on)  install -o root -g wheel -m 644 /dev/null "$FLAG" ;;
    off) rm -f "$FLAG" ;;
    *) echo "flag on|off" >&2; exit 1 ;;
  esac
  ls -l "$FLAG" 2>/dev/null || echo "$FLAG absent" ;;
--off)
  need_root
  nvram -d xegfx-vt-oop 2>/dev/null || true
  rm -f "$FLAG"
  if [ -f "$SAVE/$LIB.orig" ]; then install -o root -g wheel -m 755 "$SAVE/$LIB.orig" "$GB/$LIB"; echo "original $LIB restored"
  elif [ -f "$V/userland/$LIB" ]; then install -o root -g wheel -m 755 "$V/userland/$LIB" "$GB/$LIB"; echo "video/userland $LIB reinstalled"; fi
  if [ -d "$SAVE/XeGfx.kext" ]; then
    rm -rf "$DST"; ditto --noextattr "$SAVE/XeGfx.kext" "$DST"; chown -R root:wheel "$DST"; rebuild_aux
    echo "Previous core restored from $SAVE."
  fi
  echo "System-wide decode removed (install-video.sh state kept). Reboot." ;;
status)
  echo "nvram xegfx-vt-oop:  $(nvram xegfx-vt-oop 2>/dev/null | awk '{print $2}' || true)"
  echo "nvram xegfx-media-gt: $(nvram xegfx-media-gt 2>/dev/null | awk '{print $2}' || true)"
  ioreg -l -w0 -r -c XeGfxResident | grep -o '"XeGfxGt" = {[^}]*}' || echo "no XeGfxGt"
  if ioreg -w0 -r -n IntelAccelerator -l | grep -q XeGfxVTOOP; then echo "VT nub: present"; ioreg -w0 -r -n IntelAccelerator -l | grep -E 'IOAVD|XeGfxVTOOP' | sed 's/^ *| */  /'
  else echo "VT nub: absent"; fi
  B=$DST/Contents/MacOS/XeGfx; grep -aq 'XeGfx V2: VT nub' "$B" 2>/dev/null && echo "core: V2 build" || echo "core: not the V2 build"
  if [ -f "$GB/$LIB" ]; then nm -gU "$GB/$LIB" | grep -q _XeVTOOP_HookSelfTest && echo "$LIB: system build" || echo "$LIB: in-process build"
  else echo "$LIB: absent"; fi
  ls -l "$FLAG" 2>/dev/null || echo "$FLAG absent"
  for p in $(pgrep -x VTDecoderXPCService); do
    printf 'VTDecoderXPCService %s: ' "$p"; lsof -p "$p" 2>/dev/null | grep -q "$LIB" && echo "decoder library loaded" || echo "no decoder library (or not yours)"; done
  log show --last 30m --style compact --predicate 'subsystem == "com.hp.xegfx" AND category == "vtoop"' 2>/dev/null | tail -5 || true ;;
*) sed -n 2,19p "$0"; exit 1 ;;
esac
