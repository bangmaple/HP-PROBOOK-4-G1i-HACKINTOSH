#!/bin/bash
# install-video-integrated.sh: IntelXe video bundle 2026-12-15 (decode fix + HW encode + MFX JPEG/MPEG-2 + core JPEG key).
#   bash install-video-integrated.sh status                 read-only state (no sudo)
#   sudo bash install-video-integrated.sh files             merged libintelxeav1dec + libxejpegdec + encode ANV + libintelxevenc,
#                                                           every flag removed (inert: behaves like 374d286a)
#   sudo bash install-video-integrated.sh flag {venc|venc-av1|jpeg|jpeg-swslots|mpeg2} {on|off}
#   sudo bash install-video-integrated.sh nvram-jpeg {on|off}  NVRAM xegfx-vt-jpeg (4-byte 1) for the new core; reboot
#   sudo bash install-video-integrated.sh core              new core -> usb/arc-xegfx/video-system/core/, then
#                                                           install-video-system.sh core (Aux KC only); reboot
#   sudo bash install-video-integrated.sh core-restore      core-idrfix back the same way; NVRAM xegfx-vt-jpeg deleted; reboot
#   sudo bash install-video-integrated.sh --restore         flags off, the four new files removed, libintelxeav1dec = 374d286a,
#                                                           NVRAM xegfx-vt-jpeg deleted (core untouched: core-restore)
# Mutating subcommands refuse unless the RUNNING XeGfx core is core-idrfix (1E77768F-...) or this bundle's core
# (92AAC3DA-...). Turning things off (flag ... off, nvram-jpeg off, --restore, core-restore) is always allowed.
# Never use install-video-system.sh --off (it restores an old core and drops GT1).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GB=/Library/GPUBundles/xemtl
SAVE=/var/db/hp-xegfx-integrated
AX="$(cd "$HERE/../arc-xegfx" && pwd)"   # ~/hackintosh/usb/arc-xegfx
VSYS_CORE="$AX/video-system/core/XeGfx.kext"; IDRFIX_KEXT="$AX/video/core-idrfix/XeGfx.kext"
DEC=libintelxeav1dec.dylib; JPG=libxejpegdec.dylib; ENC=libintelxevenc.dylib; ANV=libvulkan_intel_venc.dylib
UUID_IDRFIX=1E77768F-22D1-31E6-B5B7-4D53449BDA32
UUID_NEW=92AAC3DA-EB75-3788-A05E-F4FC09B6CE63
SHA_374=374d286acd0d81dd9cbfe9bf79fb10decee09a0a3367c314d6792c39dcc5a7c5
SHA_DEC=80f0ca2589c543ec8dd43e662c097945da276c43ff6925538413168209e95efa
SHA_JPG=e5db60713e3636c9fc4b1f205c4ec34e43ad9babe7c7ec18542167cd3319a68d
SHA_ENC=39be6343f1b7965befb8ecc83ec6647659b9fd6ddcf323ac9e349942d2c5291a
SHA_ANV=f3a0aeaa3c58b526081ebf8d40743d66f017f6cd5932238f43c3659fd40f01ab
SHA_DRM=536e644bcc6eecd3b065892fb54e742ee699dbf28ab0d35a7b77c36979bef813
SHA_DRM2=8cf9deaecc3b44b1157f24e1bf6c97725607ecc2a8e8b4f009db59c8fb17c38c
SHA_CORE_NEW=0c16a33f514b948e6359f26230c139e8693f2b0de50928d313dcb7eae2f95e1f
SHA_CORE_IDRFIX=6cbf4b1aa5af01a0f06c1abf6ccaeb408330abdd2df92b98a1ab45a430258741
# libintelxeav1dec builds 'files' may replace: video-system fix 1, encode stage, jpeg stage, this bundle
KNOWN_DEC="$SHA_374 84b93e06055ec9d89bd2f85431cdb22a1958e18a60142a5ad552f9eb134048dd 8285f0d4badd7700156385b36159a03cd7daa65f52dd30811470ed025ed10a0a $SHA_DEC"
FLAGS="enable-venc enable-venc-av1 enable-vt-jpeg enable-vt-jpeg-swslots enable-vt-mpeg2"

need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
core_uuid() {
  { kmutil showloaded --bundle-identifier org.watchthelight.XeGfx 2>/dev/null; kextstat -l -b org.watchthelight.XeGfx 2>/dev/null; } |
    awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/) print $i}' | head -1
}
core_name() { case "$1" in $UUID_IDRFIX) echo core-idrfix;; $UUID_NEW) echo "integrated (idrfix + JPEG key)";; AF2D83F0-2B85-34BE-8697-674962062233) echo "12-15 core WITHOUT the idr fix";; "") echo "not loaded";; *) echo "OTHER";; esac; }
need_core() {
  local u; u=$(core_uuid)
  case "$u" in $UUID_IDRFIX|$UUID_NEW) ;; *)
    echo "refusing: the running XeGfx core is ${u:-not loaded} ($(core_name "$u")); it must be core-idrfix $UUID_IDRFIX" \
         "or this bundle's core $UUID_NEW. Reboot into core-idrfix first (it is installed on disk)." >&2; exit 1;; esac
}
verify_bundle() {
  (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }
}
put() {   # put <src> <dst> <sha>: atomic replace (a mapped old copy stays valid in running processes), then verify
  install -o root -g wheel -m 755 "$1" "$2.new"; mv -f "$2.new" "$2"
  [ "$(sha "$2")" = "$3" ] || { echo "installed $2 has the wrong sha256" >&2; exit 1; }
}
flag_set() { install -o root -g wheel -m 644 /dev/null "$GB/$1"; }
ours_installed() { [ "$(sha "$GB/$DEC")" = "$SHA_DEC" ] && [ "$(sha "$GB/$JPG")" = "$SHA_JPG" ] && [ "$(sha "$GB/$ENC")" = "$SHA_ENC" ] && [ "$(sha "$GB/$ANV")" = "$SHA_ANV" ]; }
user_own() { [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$1" || true; }
after_userland() { echo "Takes effect in NEW processes: run 'killall VTDecoderXPCService' as your user and relaunch the test app (no reboot needed)."; }

case "${1:-status}" in
status)
  u=$(core_uuid)
  echo "running XeGfx core: ${u:-?} ($(core_name "$u"))"
  echo "XeGfx on disk:      $(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16)  (idrfix 6cbf4b1a, integrated 0c16a33f)"
  echo "staged video-system core: $(sha "$VSYS_CORE/Contents/MacOS/XeGfx" | cut -c1-16)"
  for f in $DEC $JPG $ENC $ANV libdrm.2.dylib; do
    s=$(sha "$GB/$f"); n=""
    case "$s" in $SHA_374) n="(374d286a video-system fix 1)";; $SHA_DEC) n="(integrated)";; $SHA_JPG|$SHA_ENC|$SHA_ANV|$SHA_DRM|$SHA_DRM2) n="(expected)";; absent) ;; *) n="(OTHER)";; esac
    printf '  %-28s %-16s %s\n' "$f" "$(echo "$s" | cut -c1-16)" "$n"
  done
  for f in enable-vt-oop $FLAGS; do [ -e "$GB/$f" ] && printf '  %-24s ON  %s\n' "$f" "$(stat -f '%Su %Sp' "$GB/$f")" || printf '  %-24s off\n' "$f"; done
  echo "  nvram xegfx-vt-oop:  $(nvram xegfx-vt-oop 2>/dev/null | awk '{print $2}' || true)"
  echo "  nvram xegfx-vt-jpeg: $(nvram xegfx-vt-jpeg 2>/dev/null | awk '{print $2}' || true)"
  ioreg -w0 -r -n IntelAccelerator -l 2>/dev/null | grep -q XeGfxVTOOP && echo "  VT nub: present" || echo "  VT nub: absent"
  ioreg -w0 -r -n IntelAccelerator -l 2>/dev/null | grep -q AppleJPEGNumCores && echo "  VT nub carries AppleJPEGNumCores" || true
  [ -d "$SAVE" ] && ls -l "$SAVE" | sed 's/^/  saved: /' || true ;;
files)
  need_root; need_core; verify_bundle
  for f in libdrm.2.dylib libavcodec.63.dylib libavutil.61.dylib libvulkan_intel.dylib; do
    [ -f "$GB/$f" ] || { echo "$GB/$f missing" >&2; exit 1; }; done
  { d=$(sha "$GB/libdrm.2.dylib"); [ "$d" = "$SHA_DRM" ] || [ "$d" = "$SHA_DRM2" ]; } || { echo "installed libdrm.2.dylib is not the one the encode ANV was built and tested against" >&2; exit 1; }
  cur=$(sha "$GB/$DEC")
  case " $KNOWN_DEC " in *" $cur "*) ;; *) echo "installed $DEC ($cur) is not a known build: refusing" >&2; exit 1;; esac
  mkdir -p "$SAVE"; chmod 755 "$SAVE"
  [ -f "$SAVE/$DEC.$(echo "$cur" | cut -c1-8)" ] || cp -p "$GB/$DEC" "$SAVE/$DEC.$(echo "$cur" | cut -c1-8)"
  for f in $JPG $ENC $ANV; do [ -f "$GB/$f" ] && [ ! -f "$SAVE/$f.prev" ] && cp -p "$GB/$f" "$SAVE/$f.prev"; done
  for f in $FLAGS; do rm -f "$GB/$f"; done
  put "$HERE/lib/$ANV" "$GB/$ANV" "$SHA_ANV"
  put "$HERE/lib/$ENC" "$GB/$ENC" "$SHA_ENC"
  put "$HERE/lib/$JPG" "$GB/$JPG" "$SHA_JPG"
  put "$HERE/lib/$DEC" "$GB/$DEC" "$SHA_DEC"
  echo "installed $DEC (integrated), $JPG, $ENC, $ANV; every flag is off (inert, behaves like 374d286a). Backups: $SAVE"
  after_userland ;;
flag)
  need_root
  name=${2:-}; op=${3:-}
  case "$name" in venc) F=enable-venc;; venc-av1) F=enable-venc-av1;; jpeg) F=enable-vt-jpeg;; jpeg-swslots) F=enable-vt-jpeg-swslots;; mpeg2) F=enable-vt-mpeg2;;
    *) echo "flag {venc|venc-av1|jpeg|jpeg-swslots|mpeg2} {on|off}" >&2; exit 2;; esac
  case "$op" in
  on)
    need_core
    ours_installed || { echo "run 'files' first (the integrated files are not all installed)" >&2; exit 1; }
    case "$name" in
      venc-av1) [ -e "$GB/enable-venc" ] || { echo "turn 'flag venc on' first" >&2; exit 1; } ;;
      jpeg-swslots) [ -e "$GB/enable-vt-jpeg" ] || { echo "turn 'flag jpeg on' first" >&2; exit 1; } ;;
    esac
    flag_set "$F"; echo "$F ON" ;;
  off)
    rm -f "$GB/$F"
    [ "$name" = venc ] && rm -f "$GB/enable-venc-av1"
    [ "$name" = jpeg ] && rm -f "$GB/enable-vt-jpeg-swslots"
    echo "$F off" ;;
  *) echo "flag $name on|off" >&2; exit 2 ;;
  esac
  after_userland ;;
nvram-jpeg)
  need_root
  case "${2:-}" in
  on)  need_core
       [ "$(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx)" = "$SHA_CORE_NEW" ] || echo "note: the integrated core is not installed on disk yet; the key has no effect until it is"
       nvram xegfx-vt-jpeg=%01%00%00%00 ;;   # 4-byte LE 1, as xegfx-vt-oop (a plain '=1' stores ASCII '1' = 0x31 and is ignored)
  off) nvram -d xegfx-vt-jpeg 2>/dev/null || true ;;
  *) echo "nvram-jpeg on|off" >&2; exit 2 ;;
  esac
  nvram xegfx-vt-jpeg 2>/dev/null || echo "xegfx-vt-jpeg unset"
  echo "The VT nub is built at boot: reboot for this to take effect." ;;
core)
  need_root; need_core; verify_bundle
  NEWK="$HERE/core/XeGfx.kext"
  [ "$(sha "$NEWK/Contents/MacOS/XeGfx")" = "$SHA_CORE_NEW" ] || { echo "staged core sha mismatch" >&2; exit 1; }
  [ -x "$AX/install-video-system.sh" ] || [ -f "$AX/install-video-system.sh" ] || { echo "$AX/install-video-system.sh missing" >&2; exit 1; }
  mkdir -p "$SAVE"
  if [ -d "$VSYS_CORE" ] && [ ! -d "$SAVE/video-system-core-before/XeGfx.kext" ]; then
    mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"
    echo "saved the previously staged video-system core ($(sha "$VSYS_CORE/Contents/MacOS/XeGfx" | cut -c1-8)) to $SAVE/video-system-core-before"
  fi
  rm -rf "$VSYS_CORE"; ditto "$NEWK" "$VSYS_CORE"; user_own "$VSYS_CORE"
  bash "$AX/install-video-system.sh" core
  echo "Integrated core installed (Aux KC). Default (no NVRAM xegfx-vt-jpeg) = core-idrfix behaviour. Reboot." ;;
core-restore)
  need_root
  [ "$(sha "$IDRFIX_KEXT/Contents/MacOS/XeGfx")" = "$SHA_CORE_IDRFIX" ] || { echo "$IDRFIX_KEXT is not 6cbf4b1a" >&2; exit 1; }
  nvram -d xegfx-vt-jpeg 2>/dev/null || true
  rm -rf "$VSYS_CORE"; ditto "$IDRFIX_KEXT" "$VSYS_CORE"; user_own "$VSYS_CORE"
  bash "$AX/install-video-system.sh" core
  echo "core-idrfix (6cbf4b1a) reinstalled (Aux KC), xegfx-vt-jpeg deleted. Reboot." ;;
--restore|restore)
  need_root
  for f in $FLAGS; do rm -f "$GB/$f"; done
  rm -f "$GB/$JPG" "$GB/$ENC" "$GB/$ANV"
  put "$HERE/lib/libintelxeav1dec.374d286a.dylib" "$GB/$DEC" "$SHA_374"
  nvram -d xegfx-vt-jpeg 2>/dev/null || true
  echo "restored: $DEC = 374d286a, $JPG/$ENC/$ANV removed, every bundle flag off, xegfx-vt-jpeg deleted (core untouched; see core-restore)."
  after_userland ;;
*) sed -n 2,16p "$0"; exit 2 ;;
esac
