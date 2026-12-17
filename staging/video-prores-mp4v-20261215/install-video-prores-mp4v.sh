#!/bin/bash
# install-video-prores-mp4v.sh: extension of install-video-integrated.sh (video-integrated-20261215) for the ProRes
# (Vulkan compute) and MPEG-4 Part 2 (CPU) VideoToolbox decoders. NOT fixed-function hardware decode (see README).
#   bash install-video-prores-mp4v.sh status                 read-only state (no sudo)
#   sudo bash install-video-prores-mp4v.sh files             libxevtcompute 43988eb3 + libintelxeav1dec 0c801aa5 (= integrated
#                                                            80f0ca25 + patch 04); every flag of this bundle removed (inert)
#   sudo bash install-video-prores-mp4v.sh flag {prores|prores-swslots|prores-cpu|mp4v} {on|off}
#   sudo bash install-video-prores-mp4v.sh nvram-prores {on|off}   NVRAM xegfx-vt-prores (4-byte 1) for this bundle's core; reboot
#   sudo bash install-video-prores-mp4v.sh core              this bundle's core 216c87ee -> install-video-system.sh core; reboot
#   sudo bash install-video-prores-mp4v.sh core-restore [integrated|idrfix]   put the integrated core 0c16a33f (default) or
#                                                            core-idrfix 6cbf4b1a back; xegfx-vt-prores deleted; reboot
#   sudo bash install-video-prores-mp4v.sh --restore         this bundle's flags off, libxevtcompute removed,
#                                                            libintelxeav1dec back to the integrated 80f0ca25, xegfx-vt-prores deleted
# Requires the integrated bundle's files to be installed first (its libintelxeav1dec 80f0ca25). Mutating subcommands refuse
# unless the RUNNING core is core-idrfix, the integrated core or this bundle's core. Turning things off is always allowed.
# Never use install-video-system.sh --off.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GB=/Library/GPUBundles/xemtl
SAVE=/var/db/hp-xegfx-prores-mp4v
AX="$(cd "$HERE/../arc-xegfx" && pwd)"
INTEG="$(cd "$HERE/../video-integrated-20261215" && pwd)"
VSYS_CORE="$AX/video-system/core/XeGfx.kext"; IDRFIX_KEXT="$AX/video/core-idrfix/XeGfx.kext"; INTEG_KEXT="$INTEG/core/XeGfx.kext"
DEC=libintelxeav1dec.dylib; LIB=libxevtcompute.dylib
UUID_IDRFIX=1E77768F-22D1-31E6-B5B7-4D53449BDA32
UUID_INTEG=92AAC3DA-EB75-3788-A05E-F4FC09B6CE63
UUID_NEW=47C81B70-64A3-344B-A2B1-D3333C69A4CA
SHA_DEC_INTEG=80f0ca2589c543ec8dd43e662c097945da276c43ff6925538413168209e95efa
SHA_DEC=0c801aa55e811449174fd190fe985db3cbdc4604c79b9e712149f89cc9e6dfcb
SHA_LIB=43988eb3abb698528f8fa44c8cd924851cd4873c0ea77d20a41efab411892ecf
SHA_CORE_NEW=216c87ee074ca4bbf752a2516d436aeb2c688bf5209a5a0b9476845f83f5317f
SHA_CORE_INTEG=0c16a33f514b948e6359f26230c139e8693f2b0de50928d313dcb7eae2f95e1f
SHA_CORE_IDRFIX=6cbf4b1aa5af01a0f06c1abf6ccaeb408330abdd2df92b98a1ab45a430258741
FLAGS="enable-vt-prores enable-vt-prores-swslots enable-vt-prores-cpu enable-vt-mp4v"

need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
core_uuid() {
  { kmutil showloaded --bundle-identifier org.watchthelight.XeGfx 2>/dev/null; kextstat -l -b org.watchthelight.XeGfx 2>/dev/null; } |
    awk '{for(i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}$/) print $i}' | head -1
}
core_name() { case "$1" in $UUID_IDRFIX) echo core-idrfix;; $UUID_INTEG) echo "integrated (idrfix + JPEG key)";; $UUID_NEW) echo "prores-mp4v (idrfix + JPEG key + Afterburner key)";; "") echo "not loaded";; *) echo OTHER;; esac; }
need_core() {
  local u; u=$(core_uuid)
  case "$u" in $UUID_IDRFIX|$UUID_INTEG|$UUID_NEW) ;; *)
    echo "refusing: the running XeGfx core is ${u:-not loaded} ($(core_name "$u")); need core-idrfix, the integrated core or this bundle's core" >&2; exit 1;; esac
}
verify_bundle() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }; }
put() { install -o root -g wheel -m 755 "$1" "$2.new"; mv -f "$2.new" "$2"; [ "$(sha "$2")" = "$3" ] || { echo "installed $2 has the wrong sha256" >&2; exit 1; }; }
flag_set() { install -o root -g wheel -m 644 /dev/null "$GB/$1"; }
user_own() { [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$1" || true; }
after_userland() { echo "Takes effect in NEW processes: run 'killall VTDecoderXPCService' as your user and relaunch the test app (no reboot needed)."; }
core_swap() {   # core_swap <kext> <sha>
  [ "$(sha "$1/Contents/MacOS/XeGfx")" = "$2" ] || { echo "$1 is not $2" >&2; exit 1; }
  mkdir -p "$SAVE"
  if [ -d "$VSYS_CORE" ] && [ ! -d "$SAVE/video-system-core-before/XeGfx.kext" ]; then
    mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"
  fi
  rm -rf "$VSYS_CORE"; ditto "$1" "$VSYS_CORE"; user_own "$VSYS_CORE"
  bash "$AX/install-video-system.sh" core
}

case "${1:-status}" in
status)
  u=$(core_uuid)
  echo "running XeGfx core: ${u:-?} ($(core_name "$u"))"
  echo "XeGfx on disk: $(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16)  (idrfix 6cbf4b1a, integrated 0c16a33f, this bundle 216c87ee)"
  for f in $DEC $LIB libxejpegdec.dylib libvulkan_intel.dylib; do
    s=$(sha "$GB/$f"); n=""
    case "$s" in $SHA_DEC) n="(prores-mp4v: integrated + patch 04)";; $SHA_DEC_INTEG) n="(integrated 80f0ca25: no ProRes/MPEG-4 chain)";; $SHA_LIB) n="(expected)";; absent) ;; *) n="";; esac
    printf '  %-26s %-16s %s\n' "$f" "$(echo "$s" | cut -c1-16)" "$n"
  done
  for f in enable-vt-oop enable-vt-jpeg enable-vt-mpeg2 enable-venc $FLAGS; do [ -e "$GB/$f" ] && printf '  %-26s ON  %s\n' "$f" "$(stat -f '%Su %Sp' "$GB/$f")" || printf '  %-26s off\n' "$f"; done
  echo "  nvram xegfx-vt-prores: $(nvram xegfx-vt-prores 2>/dev/null | awk '{print $2}' || true)"
  ioreg -w0 -r -n IntelAccelerator -l 2>/dev/null | grep -q XeGfxVTOOP && echo "  VT nub: present" || echo "  VT nub: absent"
  ioreg -w0 -r -n IntelAccelerator -l 2>/dev/null | grep -q IOAfterburnerProResDecode && echo "  VT nub carries IOAfterburnerProResDecode" || true
  [ -d "$SAVE" ] && ls -l "$SAVE" | sed 's/^/  saved: /' || true ;;
files)
  need_root; need_core; verify_bundle
  cur=$(sha "$GB/$DEC")
  case "$cur" in $SHA_DEC_INTEG|$SHA_DEC) ;; *) echo "installed $DEC ($cur) is not the integrated 80f0ca25: run install-video-integrated.sh files first" >&2; exit 1;; esac
  for f in libavcodec.63.dylib libavutil.61.dylib libvulkan_intel.dylib; do [ -f "$GB/$f" ] || { echo "$GB/$f missing" >&2; exit 1; }; done
  mkdir -p "$SAVE"; chmod 755 "$SAVE"
  [ -f "$SAVE/$DEC.80f0ca25" ] || cp -p "$INTEG/lib/$DEC" "$SAVE/$DEC.80f0ca25"
  for f in $FLAGS; do rm -f "$GB/$f"; done
  put "$HERE/lib/$LIB" "$GB/$LIB" "$SHA_LIB"
  put "$HERE/lib/$DEC" "$GB/$DEC" "$SHA_DEC"
  echo "installed $LIB and $DEC (integrated + patch 04); every flag of this bundle is off (inert)."
  after_userland ;;
flag)
  need_root
  name=${2:-}; op=${3:-}
  case "$name" in prores) F=enable-vt-prores;; prores-swslots) F=enable-vt-prores-swslots;; prores-cpu) F=enable-vt-prores-cpu;; mp4v) F=enable-vt-mp4v;;
    *) echo "flag {prores|prores-swslots|prores-cpu|mp4v} {on|off}" >&2; exit 2;; esac
  case "$op" in
  on)
    need_core
    [ "$(sha "$GB/$DEC")" = "$SHA_DEC" ] && [ "$(sha "$GB/$LIB")" = "$SHA_LIB" ] || { echo "run 'files' first" >&2; exit 1; }
    case "$name" in prores-swslots|prores-cpu) [ -e "$GB/enable-vt-prores" ] || { echo "turn 'flag prores on' first" >&2; exit 1; } ;; esac
    flag_set "$F"; echo "$F ON" ;;
  off)
    rm -f "$GB/$F"
    [ "$name" = prores ] && rm -f "$GB/enable-vt-prores-swslots" "$GB/enable-vt-prores-cpu"
    echo "$F off" ;;
  *) echo "flag $name on|off" >&2; exit 2 ;;
  esac
  after_userland ;;
nvram-prores)
  need_root
  case "${2:-}" in
  on)  need_core
       [ "$(sha /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx)" = "$SHA_CORE_NEW" ] || echo "note: this bundle's core is not installed on disk yet; the key has no effect until it is"
       [ -e "$GB/enable-vt-prores" ] || echo "WARNING: enable-vt-prores is off: with the key, clients pick Apple's Afterburner item, its factory fails (no card) and VideoToolbox falls back to software (safe, but pointless)"
       nvram xegfx-vt-prores=%01%00%00%00 ;;
  off) nvram -d xegfx-vt-prores 2>/dev/null || true ;;
  *) echo "nvram-prores on|off" >&2; exit 2 ;;
  esac
  nvram xegfx-vt-prores 2>/dev/null || echo "xegfx-vt-prores unset"
  echo "The VT nub is built at boot: reboot for this to take effect." ;;
core)
  need_root; need_core; verify_bundle
  core_swap "$HERE/core/XeGfx.kext" "$SHA_CORE_NEW"
  echo "prores-mp4v core installed (Aux KC). Without NVRAM xegfx-vt-prores it behaves exactly like the integrated core. Reboot." ;;
core-restore)
  need_root
  nvram -d xegfx-vt-prores 2>/dev/null || true
  case "${2:-integrated}" in
  integrated) core_swap "$INTEG_KEXT" "$SHA_CORE_INTEG"; echo "integrated core 0c16a33f reinstalled (Aux KC), xegfx-vt-prores deleted. Reboot." ;;
  idrfix)     core_swap "$IDRFIX_KEXT" "$SHA_CORE_IDRFIX"; echo "core-idrfix 6cbf4b1a reinstalled (Aux KC), xegfx-vt-prores deleted. Reboot." ;;
  *) echo "core-restore [integrated|idrfix]" >&2; exit 2 ;;
  esac ;;
--restore|restore)
  need_root
  for f in $FLAGS; do rm -f "$GB/$f"; done
  rm -f "$GB/$LIB"
  if [ "$(sha "$GB/$DEC")" = "$SHA_DEC" ]; then put "$INTEG/lib/$DEC" "$GB/$DEC" "$SHA_DEC_INTEG"; fi
  nvram -d xegfx-vt-prores 2>/dev/null || true
  echo "restored: $DEC = integrated 80f0ca25 (if it was ours), $LIB removed, this bundle's flags off, xegfx-vt-prores deleted (core untouched: core-restore)."
  after_userland ;;
*) sed -n 2,17p "$0"; exit 2 ;;
esac
