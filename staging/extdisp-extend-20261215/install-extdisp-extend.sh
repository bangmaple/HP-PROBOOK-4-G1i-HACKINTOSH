#!/bin/bash
# extdisp-extend-20261215 (X3): HDMI as an EXTENDED desktop (macOS sees two displays) instead of the X1 mirror.
# Three kexts, all inert until NVRAM xegfx-disp-extend=1.  One change per boot:
#   bash      install-extdisp-extend.sh status        read-only: running/disk hashes, NVRAM gates, ioreg, X3 log lines
#   sudo bash install-extdisp-extend.sh core          XeGfx core e4c3.. (X2 + X3) via arc-xegfx install-video-system.sh core
#   sudo bash install-extdisp-extend.sh display       XeGfxDisplay 0.6.5 (XeGfxExtFramebuffer: rotation scaler + timing range, hotplug, sleep) -> /L/E + Aux KC
#   sudo bash install-extdisp-extend.sh accel         XeGfxAccel 0.1.13 (0.1.12 + S1 sleep gate for the head-5 worker)
#   sudo bash install-extdisp-extend.sh display-back  the XeGfxDisplay that display replaced (saved in disp-prev) back
#   sudo bash install-extdisp-extend.sh accel-back    the accel 'accel' replaced (saved in x3b-prev) back
#   sudo bash install-extdisp-extend.sh agdc          XeGfxAGDC 0.1.1 (X3e: CoreDisplay display pipe for the external display)
#   sudo bash install-extdisp-extend.sh agdc-back     XeGfxAGDC 0.1 back
#   sudo bash install-extdisp-extend.sh core-hotplug  the ONE merged core 0fa8f707: X3 rev 2 + X3k hotplug + hdmi-audio-x3 + S2 + X3k sleep + fastclose
#   sudo bash install-extdisp-extend.sh core-hotplug-back   core afac5f62 (shutdown-fast-x3 kit) back
#   sudo bash install-extdisp-extend.sh core-x3p      merged core + X3p 38354209 (eDP no longer black after a pipe B replug/unplug)
#   sudo bash install-extdisp-extend.sh core-x3p-back the merged core 0fa8f707 back
#   sudo bash install-extdisp-extend.sh display-x3q   XeGfxDisplay 0.6.6 (X3q: panel stays online across an external unplug/replug); back = "display" (0.6.5)
# X4 (two extended displays, HDMI + Type-C DP; one change per boot, in this order):
#   sudo bash install-extdisp-extend.sh core-x4       core c06d7fce (merged + X3p + X4); ext=1/2 behave as core-x3p.  back: core-x4-back (core-x3p)
#   sudo bash install-extdisp-extend.sh display-x4    XeGfxDisplay 0.7.0 (second XeGfxExtFramebuffer, index 2).  back: display-x3q (0.6.6)
#   sudo bash install-extdisp-extend.sh accel-x4      XeGfxAccel 0.1.14 (head 6, second copy worker, PLANE_SURF_1_C).  back: accel (0.1.13)
#   sudo bash install-extdisp-extend.sh ext 3         NVRAM xegfx-disp-ext=3 (2 = one extended display, as before)
# X5 (zero-copy flips on the external pipes), on top of X4, one per boot:
#   sudo bash install-extdisp-extend.sh core-x5       core a843a74c (core-x4 + flip-slot growth + xgX3Flip).  back: core-x5-back (core-x4)
#   sudo bash install-extdisp-extend.sh accel-x5      XeGfxAccel 0.1.15 (needs core-x5).  back: accel-x4 (0.1.14)
# X6 (cold hotplug: no external display needed at boot), on top of X5, one per boot:
#   sudo bash install-extdisp-extend.sh core-x6       core b8d75e35 (core-x5 + X6).  back: core-x6-back (core-x5)
# X7, one per boot:
#   sudo bash install-extdisp-extend.sh accel-x7      XeGfxAccel 0.1.17 (external flips complete at arming; GT limit reasons in GS1).  back: accel-x6
#   sudo bash install-extdisp-extend.sh display-x7    XeGfxDisplay 0.7.1 (IOFBProbeOptions: Rotation for the external displays).  back: display-x4
#   sudo bash install-extdisp-extend.sh accel-x7b     XeGfxAccel 0.1.18 (rotation: frames WindowServer already rotated).  back: accel-x7
#   sudo bash install-extdisp-extend.sh display-x7b   XeGfxDisplay 0.7.2 (rotation: current mode follows IOFBTransform).  back: display-x7
#   sudo bash install-extdisp-extend.sh accel-x8      XeGfxAccel 0.1.19 (0.1.18 + X8 surface-reuse diagnostics, quieter resource log).  back: accel-x7b
#   sudo bash install-extdisp-extend.sh accel-x8b     XeGfxAccel 0.1.20 (0.1.19 + per-transaction completion for heads 5/6).  back: accel-x8
#   sudo bash install-extdisp-extend.sh accel-x9      XeGfxAccel 0.1.21 (0.1.20 + external flips no longer wait for the latch after arming).  back: accel-x8b
#   sudo bash install-extdisp-extend.sh core-x6b      core b46429e3 = core-x6 + panic fix (USE THIS, not core-x6).  back: core-x6b-back (core-x5)
#   sudo bash install-extdisp-extend.sh accel-x6      XeGfxAccel 0.1.16 (0.1.15 + late pipe for a hot-plugged head; needs core-x5/x6).  back: accel-x5
#   sudo bash install-extdisp-extend.sh hotplug on|off   NVRAM xegfx-disp-hotplug (needs core-hotplug + display 0.6.3)
#   sudo bash install-extdisp-extend.sh extend on|off NVRAM xegfx-disp-extend (needs xegfx-disp-ext=1); reboot
#   sudo bash install-extdisp-extend.sh restore       gate off + the three previous kexts back (one Aux KC rebuild)
# Only the Auxiliary KC is rebuilt; BootKernelExtensions.kc and OCBOOT are never touched.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
AX="$(cd "$HERE/../arc-xegfx" && pwd)"
XF="$(cd "$HERE/../extdisp-fix-20261215" && pwd)"
VSYS_CORE="$AX/video-system/core/XeGfx.kext"
SAVE=/var/db/hp-xegfx-extdisp-extend
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
CORE_OLD=5b1869b38346293e213450cc451637faa78e41c41a6f6f97dfa150225680b85c   # extdisp-fix X2 (running 12-15 17:36)
CORE_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  core\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
DISP_OLD=aca207b0a309304e686631ea63625abd46e42e0f0bc0ec3d008f470cd8fa29ac   # XeGfxDisplay 0.5.1 PI1
DISP_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  display\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")
ACC_OLD=d035794a1aa913ba5b6f05a3c954690dd0a53fd4346802acaefd0a70f0e2e8a5    # XeGfxAccel 0.1
CORE_X3A=2edff6a7c4260e7f10898f9069e69450ddf56a950aac4a662854488c95a749f8   # first X3 core (installed 12-15 18:2x, no fallback)
ACC_X3A=609ca54f5d7d49e1292b6a98900c282b28ccc60f738a9cbeaeed9af094138029    # X3 rev 1 accel 0.1.1
ACC_GS1=bb028fe3e5894787ebf908a7719f9e717e894747578524575156a78af0087cb2    # 0.1.2 = 0.1.1 + gpu-sensors GS1
ACC_GS3=a56ec756d204e2a0340c5f7e695ad95b5768662d7215c7c5bcd90fa622890685    # 0.1.5 = 09..13 (X3, X3b, GS1..GS3)
ACC_X3C=4c27276c5c750a2377182b7b366b7066912a06fd6e63f8917f7189f777472c67    # 0.1.6 = 0.1.5 + 14 (X3c)
ACC_X3F=b2d85adbc7ba1ecf43b81f6015b70d1707e59091ee692a3313526922486afb66    # 0.1.7 = 0.1.6 + 16 (X3f diag)
ACC_X3G=0d7f545934b2d1169ad0398f00ceab6e56eb861561c7e72e76cb11f5b7927aef    # 0.1.8 = 0.1.7 + 17 (X3g clflush)
ACC_X3H=147a32959209f243db9078fd716bdcdd905217caf1de9c61ba5324af5cd1206e    # 0.1.9 = 0.1.8 + 18 (X3h surf rewrite)
ACC_X3I=d748861f4394b5dadcfc049b4712d8da73bc97fc22a22b61850f017bdf4912db    # 0.1.10 = 0.1.9 + 19 (X3i async)
ACC_X3R=4cf2c9d052457fa5b45f6c45ed9f0fd5496a4bdd2923bf2ad550b33d6615b806    # 0.1.11 = 0.1.10 + 20 (X3r rotation)
ACC_X3J=99923fcc9728294a6dda6b3dceef8c3a067258ed827f617ad4137a33897976d4    # 0.1.12 = 0.1.11 + 21 (X3j boot-arm race)
CORE_FC=afac5f62ea8bf15288d154dd96e1075974b477eb301cd2d600b7aca693e94530   # shutdown-fast-x3: 2edff6a7 + patch 20 (fastclose)
DISP_X3A=00d7174aa8f353881c24460727899d9e999746fb01117b22eaf826576c072a12   # first X3 display (pointer-check bug)
DISP_X3B=904c628d9294df320f3eb69ec99839fee3c2c72ebe804fb13ece61ed1ca6ceb0   # X3 display rev 2 (own dependent ID, index 0)
DISP_X3D=833a642d2c392c144e20c35ff85d15eb0162e42508966e3bbc51dce9e5956654   # 0.6.1 (dependent index 1)
DISP_X3R=e5800bb855ae860f4c43648f0c01181e9a30af87ee8b84a9882897c57e7d6b25   # 0.6.2 (rotation)
DISP_X3K=442cebf65305fef6ca85c0c27034de71404451f6f6f41aa8eb11e6605167dfd0   # 0.6.3 (hotplug)
DISP_X3S=f64401e9efbf672748e4bbb2cf979873e7065f5ee439b9fe93760e1abde90e35   # 0.6.4 (keepalive off while asleep)
DISP_X3Q=$(sed -n 's/^\([0-9a-f]\{64\}\)  display-x3q\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")   # 0.6.6 (X3q)
ACC_X4=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x4\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.14 (X4 head 6)
DISP_X4=$(sed -n 's/^\([0-9a-f]\{64\}\)  display-x4\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")   # 0.7.0 (X4)
CORE_X4=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-x4\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")   # merged + X3p + X4
CORE_X3P=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-x3p\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
ACC_X5=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x5\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.15 (X5 zero-copy)
CORE_X5=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-x5\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")   # core-x4 + X5
ACC_X6=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x6\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.16 (X6 late pipe)
CORE_X6=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-x6\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")   # core-x5 + X6 cold hotplug
CORE_X6B=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-x6b\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")   # core-x6 + X6b snapshot fix (panic 12-16 02:51)
ACC_X7=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x7\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.17 (X7 pipelined flips)
DISP_X7=$(sed -n 's/^\([0-9a-f]\{64\}\)  display-x7\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")   # 0.7.1 (X7 rotation)
ACC_X7B=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x7b\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.18 (X7b pre-rotated frames)
DISP_X7B=$(sed -n 's/^\([0-9a-f]\{64\}\)  display-x7b\/XeGfxDisplay.kext\/Contents\/MacOS\/XeGfxDisplay$/\1/p' "$HERE/SHA256SUMS")   # 0.7.2 (X7b current mode follows IOFBTransform)
ACC_X8=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x8\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.19 (X8 surface diag)
ACC_X8B=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x8b\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.20 (X8b per-transaction completion)
ACC_X9=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x9\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")   # 0.1.21 (X9 just-in-time latch wait)
ACC_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
sha() { [ -f "$1" ] && shasum -a 256 "$1" | cut -c1-64 || echo absent; }
check_sums() { (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || { echo "SHA256SUMS mismatch: staged files changed" >&2; exit 1; }; }
rebuild_aux() {
  rm -f /private/tmp/AuxKC.new
  kmutil create -n aux --volume-root / --allow-missing-kdk \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc \
    --repository /Library/Extensions -A /private/tmp/AuxKC.new -z
  ditto --noextattr /private/tmp/AuxKC.new "$AUX"
  echo "Aux KC rebuilt: $(stat -f %z "$AUX") bytes"
}
swap_le() {   # swap_le <name> <staged kext> <want sha> <allowed current sha...>
  local name=$1 src=$2 want=$3; shift 3
  local dst="$LE/$name.kext" cur ok=0
  [ "$(sha "$src/Contents/MacOS/$name")" = "$want" ] || { echo "$src is not $want" >&2; exit 1; }
  cur=$(sha "$dst/Contents/MacOS/$name")
  for a in "$@"; do [ "$cur" = "$a" ] && ok=1; done
  [ $ok = 1 ] || { echo "installed $name is ${cur:0:16}, not one this step expects; stop" >&2; exit 1; }
  mkdir -p "$SAVE"
  if [ ! -d "$SAVE/$name.kext" ] && [ "$cur" != "$want" ]; then ditto --noextattr "$dst" "$SAVE/$name.kext"; echo "saved $name ${cur:0:16} to $SAVE"; fi
  rm -rf "$dst"; ditto --noextattr "$src" "$dst"; chown -R root:wheel "$dst"; chmod -R go-w "$dst"
  codesign --verify "$dst"
}
case "${1:-status}" in
status)
  echo "XeGfx core     on disk $(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-16)  (5b1869b3 = X2, ${CORE_NEW:0:8} = this, 2edff6a7 = X3 rev1, afac5f62 = X3 rev1 + fastclose)"
  echo "XeGfxDisplay   on disk $(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | cut -c1-16)  (aca207b0 = 0.5.1, ${DISP_NEW:0:8} = this)"
  echo "XeGfxAccel     on disk $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-16)  (d035794a = 0.1, ${ACC_NEW:0:8} = this)"
  kextstat 2>/dev/null | grep -E 'org.watchthelight.XeGfx(Display|Accel)? ' | awk '{print "loaded:", $6, $7, $8}' || true
  for k in xegfx-disp-ext xegfx-disp-extend xegfx-disp-hotplug xegfx-disp-kms; do echo "nvram $k: $(nvram $k 2>/dev/null | awk '{print $2}' || true)"; done
  echo "-- ioreg"
  ioreg -rw0 -c XeGfxExtDisplayNub 2>/dev/null | grep -E 'fb-index|xegfx-ext-version' || echo "no XeGfxExtDisplayNub (gate off, no display at boot, or old core)"
  ioreg -rw0 -c XeGfxExtFramebuffer 2>/dev/null | grep -E 'XeGfxL0Ready|XeGfxExtPresent|XeGfxExtScanout|IOFBCurrentPixelCount"|IOAccelIndex|XeGfxFbPowerState' || echo "no XeGfxExtFramebuffer"
  for c in xegfxaccel_heads_published xegfxaccel_heads_registered xegfxaccel_heads_piped xegfxaccel_iop_ok_h4 xegfxaccel_iop_ok_h5; do
    printf '%s = %s\n' "$c" "$(sysctl -n debug.$c 2>/dev/null || echo '-')"; done
  system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|Display Type|Main Display|Mirror|Online|^ {8}[A-Za-z].*:$' | head -20 || true
  echo "-- last boot X1/X2/X3 lines"
  /usr/bin/log show --last boot --style compact --predicate '(senderImagePath CONTAINS "XeGfx") AND (eventMessage CONTAINS "X1" OR eventMessage CONTAINS "X2" OR eventMessage CONTAINS "X3" OR eventMessage CONTAINS "head 5" OR eventMessage CONTAINS "flip_done" OR eventMessage CONTAINS "underrun")' 2>/dev/null | grep -v "VBT child" | tail -30 || true ;;
core)
  need_root; check_sums
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_FC" ] && { echo "installed core is afac5f62 (shutdown-fast-x3, includes X3 rev 1): it already has extend support; use that kit's installer for core changes" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_OLD"|"$CORE_NEW"|"$CORE_X3A") ;;
    *) echo "installed core is not 5b1869b3 (extdisp-fix X2) or an X3 build: stop" >&2; exit 1;; esac
  mkdir -p "$SAVE"
  [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$HERE/core/XeGfx.kext" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_NEW" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "X3 core installed. Without NVRAM xegfx-disp-extend it behaves like 5b1869b3 (mirror with xegfx-disp-ext=1). Reboot." ;;
display)
  need_root; check_sums
  [ "$(nvram xegfx-disp-ext 2>/dev/null | awk '{print $2}')" = "%03%00%00%00" ] && { echo "NVRAM xegfx-disp-ext is 3 (two extended displays): run 'sudo bash $0 ext 2' and reboot first" >&2; exit 1; }
  cur=$(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay)
  if [ "$cur" != "$DISP_NEW" ]; then
    rm -rf "$SAVE/disp-prev"; mkdir -p "$SAVE/disp-prev"; ditto --noextattr "$LE/XeGfxDisplay.kext" "$SAVE/disp-prev/XeGfxDisplay.kext"
    echo "saved the current XeGfxDisplay ${cur:0:16} to $SAVE/disp-prev (display-back restores it)"; fi
  swap_le XeGfxDisplay "$HERE/display/XeGfxDisplay.kext" "$DISP_NEW" "$DISP_OLD" "$DISP_NEW" "$DISP_X3A" "$DISP_X3B" "$DISP_X3D" "$DISP_X3R" "$DISP_X3K" "$DISP_X3S" "$DISP_X3Q" "$DISP_X4"
  rebuild_aux
  echo "XeGfxDisplay 0.6.0 installed. The panel path is unchanged; XeGfxExtFramebuffer only binds an XeGfxExtDisplayNub. Reboot." ;;
core-x4|core-x4-back)   # X4: core with the second extended display (pipe C) at NVRAM xegfx-disp-ext=3
  need_root; check_sums
  if [ "$1" = core-x4 ]; then SRCK="$HERE/core-x4/XeGfx.kext"; EXP=$CORE_X4; else SRCK="$HERE/core-x3p/XeGfx.kext"; EXP=$CORE_X3P; fi
  WANT=$(sha "$SRCK/Contents/MacOS/XeGfx")
  [ -n "$EXP" ] && [ "$WANT" = "$EXP" ] || { echo "staged core is not the checksummed one" >&2; exit 1; }
  cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
  case "$cur" in "$CORE_X3P"|"$CORE_X4") ;; "$CORE_X5") echo "core-x5 is installed: run core-x5-back first" >&2; exit 1;; *) echo "installed core is not core-x3p 38354209 / core-x4: install core-x3p first" >&2; exit 1;; esac
  [ "$1" = core-x4-back ] && [ "$(nvram xegfx-disp-ext 2>/dev/null | awk '{print $2}')" = "%03%00%00%00" ] && { nvram xegfx-disp-ext=%02%00%00%00; echo "NVRAM xegfx-disp-ext 3 -> 2"; }
  mkdir -p "$SAVE"
  [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$SRCK" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$WANT" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core $(echo $WANT | cut -c1-8) installed. Reboot." ;;
display-x4)   # X4: XeGfxDisplay 0.7.0 over 0.6.6 (or 0.6.5); 'display-x3q' puts 0.6.6 back
  need_root; check_sums
  [ -n "$DISP_X4" ] || { echo "display-x4 not in SHA256SUMS" >&2; exit 1; }
  swap_le XeGfxDisplay "$HERE/display-x4/XeGfxDisplay.kext" "$DISP_X4" "$DISP_NEW" "$DISP_X3Q" "$DISP_X4" "$DISP_X7"
  rebuild_aux
  echo "XeGfxDisplay 0.7.0 installed (rollback: sudo bash $0 display-x3q). Reboot." ;;
accel-x9)   # X9: XeGfxAccel 0.1.21 over 0.1.20; 'accel-x8b' puts 0.1.20 back
  need_root; check_sums
  [ -n "$ACC_X9" ] || { echo "accel-x9 not in SHA256SUMS" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "install core-x6b (and reboot) first" >&2; exit 1;; esac
  swap_le XeGfxAccel "$HERE/accel-x9/XeGfxAccel.kext" "$ACC_X9" "$ACC_X8B" "$ACC_X9"
  rebuild_aux
  echo "XeGfxAccel 0.1.21 installed (rollback: sudo bash $0 accel-x8b; A/B: boot-arg xegfxx3pipe2=0). Reboot." ;;
accel-x8b)   # X8b: XeGfxAccel 0.1.20 over 0.1.19; 'accel-x8' puts 0.1.19 back
  need_root; check_sums
  [ -n "$ACC_X8B" ] || { echo "accel-x8b not in SHA256SUMS" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "install core-x6b (and reboot) first" >&2; exit 1;; esac
  swap_le XeGfxAccel "$HERE/accel-x8b/XeGfxAccel.kext" "$ACC_X8B" "$ACC_X8" "$ACC_X8B" "$ACC_X9"
  rebuild_aux
  echo "XeGfxAccel 0.1.20 installed (rollback: sudo bash $0 accel-x8; A/B: boot-arg xegfxx8txn=0). Reboot." ;;
accel-x8)   # X8: XeGfxAccel 0.1.19 over 0.1.18; 'accel-x7b' puts 0.1.18 back
  need_root; check_sums
  [ -n "$ACC_X8" ] || { echo "accel-x8 not in SHA256SUMS" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "install core-x6b (and reboot) first" >&2; exit 1;; esac
  swap_le XeGfxAccel "$HERE/accel-x8/XeGfxAccel.kext" "$ACC_X8" "$ACC_X7B" "$ACC_X8" "$ACC_X8B"
  rebuild_aux
  echo "XeGfxAccel 0.1.19 installed (rollback: sudo bash $0 accel-x7b; diag off: boot-arg xegfxx8diag=0). Reboot." ;;
accel-x7b)   # X7b: XeGfxAccel 0.1.18 over 0.1.17; 'accel-x7' puts 0.1.17 back
  need_root; check_sums
  [ -n "$ACC_X7B" ] || { echo "accel-x7b not in SHA256SUMS" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "install core-x6b (and reboot) first" >&2; exit 1;; esac
  swap_le XeGfxAccel "$HERE/accel-x7b/XeGfxAccel.kext" "$ACC_X7B" "$ACC_X7" "$ACC_X7B" "$ACC_X8"
  rebuild_aux
  echo "XeGfxAccel 0.1.18 installed (rollback: sudo bash $0 accel-x7). Reboot." ;;
display-x7b)   # X7b: XeGfxDisplay 0.7.2 over 0.7.1; 'display-x7' puts 0.7.1 back
  need_root; check_sums
  [ -n "$DISP_X7B" ] || { echo "display-x7b not in SHA256SUMS" >&2; exit 1; }
  swap_le XeGfxDisplay "$HERE/display-x7b/XeGfxDisplay.kext" "$DISP_X7B" "$DISP_X7" "$DISP_X7B"
  rebuild_aux
  echo "XeGfxDisplay 0.7.2 installed (rollback: sudo bash $0 display-x7). Reboot." ;;
accel-x7)   # X7: XeGfxAccel 0.1.17 over 0.1.16; 'accel-x6' puts 0.1.16 back
  need_root; check_sums
  [ -n "$ACC_X7" ] || { echo "accel-x7 not in SHA256SUMS" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "install core-x6b (and reboot) first" >&2; exit 1;; esac
  swap_le XeGfxAccel "$HERE/accel-x7/XeGfxAccel.kext" "$ACC_X7" "$ACC_X6" "$ACC_X7" "$ACC_X7B"
  rebuild_aux
  echo "XeGfxAccel 0.1.17 installed (rollback: sudo bash $0 accel-x6; A/B without reinstall: boot-arg xegfxx3latchwait=1). Reboot." ;;
display-x7)   # X7: XeGfxDisplay 0.7.1 over 0.7.0; 'display-x4' puts 0.7.0 back
  need_root; check_sums
  [ -n "$DISP_X7" ] || { echo "display-x7 not in SHA256SUMS" >&2; exit 1; }
  swap_le XeGfxDisplay "$HERE/display-x7/XeGfxDisplay.kext" "$DISP_X7" "$DISP_X4" "$DISP_X7" "$DISP_X7B"
  rebuild_aux
  echo "XeGfxDisplay 0.7.1 installed (rollback: sudo bash $0 display-x4). Reboot." ;;
core-x6b|core-x6b-back)   # X6b: core-x6 + flip-snapshot panic fix; back = core-x5
  need_root; check_sums
  if [ "$1" = core-x6b ]; then SRCK="$HERE/core-x6b/XeGfx.kext"; EXP=$CORE_X6B; else SRCK="$HERE/core-x5/XeGfx.kext"; EXP=$CORE_X5; fi
  WANT=$(sha "$SRCK/Contents/MacOS/XeGfx")
  [ -n "$EXP" ] && [ "$WANT" = "$EXP" ] || { echo "staged core is not the checksummed one" >&2; exit 1; }
  cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
  case "$cur" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "installed core is not core-x5 / core-x6 / core-x6b" >&2; exit 1;; esac
  mkdir -p "$SAVE"
  [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$SRCK" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$WANT" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core $(echo $WANT | cut -c1-8) installed. Reboot." ;;
core-x6|core-x6-back)   # X6: core-x5 + cold hotplug
  need_root; check_sums
  if [ "$1" = core-x6 ]; then SRCK="$HERE/core-x6/XeGfx.kext"; EXP=$CORE_X6; else SRCK="$HERE/core-x5/XeGfx.kext"; EXP=$CORE_X5; fi
  WANT=$(sha "$SRCK/Contents/MacOS/XeGfx")
  [ -n "$EXP" ] && [ "$WANT" = "$EXP" ] || { echo "staged core is not the checksummed one" >&2; exit 1; }
  cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
  case "$cur" in "$CORE_X5"|"$CORE_X6") ;; *) echo "installed core is not core-x5 a843a74c / core-x6: install core-x5 first" >&2; exit 1;; esac
  mkdir -p "$SAVE"
  [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$SRCK" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$WANT" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core $(echo $WANT | cut -c1-8) installed. Reboot." ;;
accel-x6)   # X6: XeGfxAccel 0.1.16 over 0.1.14 / 0.1.15; 'accel-x5' puts 0.1.15 back
  need_root; check_sums
  [ -n "$ACC_X6" ] || { echo "accel-x6 not in SHA256SUMS" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "install core-x6b (and reboot) first" >&2; exit 1;; esac
  swap_le XeGfxAccel "$HERE/accel-x6/XeGfxAccel.kext" "$ACC_X6" "$ACC_X4" "$ACC_X5" "$ACC_X6" "$ACC_X7"
  rebuild_aux
  echo "XeGfxAccel 0.1.16 installed (rollback: sudo bash $0 accel-x5). Reboot." ;;
core-x5|core-x5-back)   # X5: core-x4 + zero-copy support (growable flip slots, xgX3Flip)
  need_root; check_sums
  if [ "$1" = core-x5 ]; then SRCK="$HERE/core-x5/XeGfx.kext"; EXP=$CORE_X5; else SRCK="$HERE/core-x4/XeGfx.kext"; EXP=$CORE_X4; fi
  WANT=$(sha "$SRCK/Contents/MacOS/XeGfx")
  [ -n "$EXP" ] && [ "$WANT" = "$EXP" ] || { echo "staged core is not the checksummed one" >&2; exit 1; }
  cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
  case "$cur" in "$CORE_X4"|"$CORE_X5") ;; "$CORE_X6") echo "core-x6 is installed: run core-x6-back first" >&2; exit 1;; *) echo "installed core is not core-x4 c06d7fce / core-x5: install core-x4 first" >&2; exit 1;; esac
  if [ "$1" = core-x5-back ]; then case "$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel)" in "$ACC_X5"|"$ACC_X6")
    echo "XeGfxAccel 0.1.15/0.1.16 is installed: run 'sudo bash $0 accel-x4' and reboot first" >&2; exit 1;; esac; fi
  mkdir -p "$SAVE"
  [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$SRCK" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$WANT" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core $(echo $WANT | cut -c1-8) installed. Reboot." ;;
accel-x5)   # X5: XeGfxAccel 0.1.15 over 0.1.14; 'accel-x4' puts 0.1.14 back
  need_root; check_sums
  [ -n "$ACC_X5" ] || { echo "accel-x5 not in SHA256SUMS" >&2; exit 1; }
  case "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" in "$CORE_X5"|"$CORE_X6"|"$CORE_X6B") ;; *) echo "install core-x5/x6b (and reboot) first" >&2; exit 1;; esac
  swap_le XeGfxAccel "$HERE/accel-x5/XeGfxAccel.kext" "$ACC_X5" "$ACC_X4" "$ACC_X5" "$ACC_X6"
  rebuild_aux
  echo "XeGfxAccel 0.1.15 installed (rollback: sudo bash $0 accel-x4; copy-only A/B: boot-arg xegfxx3copy=1). Reboot." ;;
accel-x4)   # X4: XeGfxAccel 0.1.14 over 0.1.13; 'accel' puts 0.1.13 back
  need_root; check_sums
  [ -n "$ACC_X4" ] || { echo "accel-x4 not in SHA256SUMS" >&2; exit 1; }
  swap_le XeGfxAccel "$HERE/accel-x4/XeGfxAccel.kext" "$ACC_X4" "$ACC_NEW" "$ACC_X4" "$ACC_X5"
  rebuild_aux
  echo "XeGfxAccel 0.1.14 installed (rollback: sudo bash $0 accel). Reboot." ;;
ext)   # NVRAM xegfx-disp-ext: 1 HDMI, 2 + Type-C DP, 3 = two extended displays (X4)
  need_root
  case "${2:-}" in
    1|2|3) nvram xegfx-disp-ext=%0${2}%00%00%00 ;;
    *) echo "ext 1|2|3" >&2; exit 2 ;;
  esac
  nvram xegfx-disp-ext; echo "Reboot." ;;
display-x3q)   # X3q: XeGfxDisplay 0.6.6 over 0.6.5; 'display' puts 0.6.5 back
  need_root; check_sums
  [ -n "$DISP_X3Q" ] || { echo "display-x3q not in SHA256SUMS" >&2; exit 1; }
  [ "$(nvram xegfx-disp-ext 2>/dev/null | awk '{print $2}')" = "%03%00%00%00" ] && { echo "NVRAM xegfx-disp-ext is 3 (two extended displays): run 'sudo bash $0 ext 2' and reboot first" >&2; exit 1; }
  swap_le XeGfxDisplay "$HERE/display-x3q/XeGfxDisplay.kext" "$DISP_X3Q" "$DISP_NEW" "$DISP_X3Q" "$DISP_X4"
  rebuild_aux
  echo "XeGfxDisplay 0.6.6 installed (rollback: sudo bash $0 display). Reboot." ;;
accel)
  need_root; check_sums
  [ "$(nvram xegfx-disp-ext 2>/dev/null | awk '{print $2}')" = "%03%00%00%00" ] && { echo "NVRAM xegfx-disp-ext is 3 (two extended displays): run 'sudo bash $0 ext 2' and reboot first" >&2; exit 1; }
  cur=$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel)
  if [ "$cur" != "$ACC_NEW" ]; then
    rm -rf "$SAVE/x3b-prev"; mkdir -p "$SAVE/x3b-prev"; ditto --noextattr "$LE/XeGfxAccel.kext" "$SAVE/x3b-prev/XeGfxAccel.kext"
    echo "saved the current accel ${cur:0:16} to $SAVE/x3b-prev (accel-back restores it)"; fi
  swap_le XeGfxAccel "$HERE/accel/XeGfxAccel.kext" "$ACC_NEW" "$ACC_OLD" "$ACC_NEW" "$ACC_X3A" "$ACC_GS1" "$ACC_GS3" "$ACC_X3C" "$ACC_X3F" "$ACC_X3G" "$ACC_X3H" "$ACC_X3I" "$ACC_X3R" "$ACC_X3J" "$ACC_X4"
  rebuild_aux
  echo "XeGfxAccel $(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" $LE/XeGfxAccel.kext/Contents/Info.plist) installed ($(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)). Reboot." ;;
core-hotplug|core-hotplug-back)
  need_root; check_sums
  # the ONE merged core: X3 rev 2 + X3k hotplug (22) + hdmi-audio-x3 (23) + fastclose (20) last
  if [ "$1" = core-hotplug ]; then SRCK="$HERE/core-merged/XeGfx.kext"; else SRCK="$HOME/hackintosh/usb/shutdown-fast-x3-20261215/core/XeGfx.kext"; fi
  WANT=$(sha "$SRCK/Contents/MacOS/XeGfx"); HP=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-merged\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
  X3K=20b60faf41a864700d10f008e97edaa95ec50001f4b853ef560d9080d18a3903   # hotplug-only core (superseded)
  AUD=3fa2fd321b9763d5e824cc82aac2d8d67b84c8c4061538ec2de5576d60d43cd6   # hdmi-audio-x3 core (superseded)
  MRG1=a7f550ca94f22faa025eb9e4f8ee11429e9efcb1e597360b488ad8f44515ef78  # merged core without S2 (superseded)
  S2C=bae06ed2   # sleep-audit S2 core on afac5f62 (prefix; superseded)
  [ "$1" = core-hotplug-back ] || [ "$WANT" = "$HP" ] || { echo "staged hotplug core is not the checksummed one" >&2; exit 1; }
  [ "$1" = core-hotplug ] || [ "$WANT" = "$CORE_FC" ] || { echo "shutdown-fast-x3 core/ is not afac5f62" >&2; exit 1; }
  cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx); [ "${cur:0:8}" = "$S2C" ] && cur=$CORE_FC
  case "$cur" in "$CORE_FC"|"$HP"|"$X3K"|"$AUD"|"$MRG1") ;; *) echo "installed core is not afac5f62 / merged / hotplug-only / hdmi-audio-x3: stop" >&2; exit 1;; esac
  mkdir -p "$SAVE"
  [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$SRCK" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$WANT" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  [ "$1" = core-hotplug-back ] && { nvram -d xegfx-disp-hotplug 2>/dev/null || true; }
  echo "core $(echo $WANT | cut -c1-8) installed (xegfx-fastclose and the other gates unchanged). Reboot." ;;
core-x3p|core-x3p-back)
  need_root; check_sums
  # X3p (patch 27): merged core + PLANE_SURF_1_A put back after a pipe B commit; back = the merged core 0fa8f707
  HP=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-merged\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
  XP=$(sed -n 's/^\([0-9a-f]\{64\}\)  core-x3p\/XeGfx.kext\/Contents\/MacOS\/XeGfx$/\1/p' "$HERE/SHA256SUMS")
  if [ "$1" = core-x3p ]; then SRCK="$HERE/core-x3p/XeGfx.kext"; EXP=$XP; else SRCK="$HERE/core-merged/XeGfx.kext"; EXP=$HP; fi
  WANT=$(sha "$SRCK/Contents/MacOS/XeGfx")
  [ -n "$EXP" ] && [ "$WANT" = "$EXP" ] || { echo "staged core is not the checksummed one" >&2; exit 1; }
  cur=$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)
  case "$cur" in "$HP"|"$XP") ;; *) echo "installed core is not the merged core 0fa8f707 / x3p: install core-hotplug first" >&2; exit 1;; esac
  mkdir -p "$SAVE"
  [ -d "$SAVE/video-system-core-before/XeGfx.kext" ] || { mkdir -p "$SAVE/video-system-core-before"; ditto "$VSYS_CORE" "$SAVE/video-system-core-before/XeGfx.kext"; }
  rm -rf "$VSYS_CORE"; ditto "$SRCK" "$VSYS_CORE"
  [ -n "${SUDO_UID:-}" ] && chown -R "$SUDO_UID:${SUDO_GID:-20}" "$VSYS_CORE" || true
  bash "$AX/install-video-system.sh" core
  [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$WANT" ] || { echo "installed core has the wrong sha256" >&2; exit 1; }
  echo "core $(echo $WANT | cut -c1-8) installed (NVRAM gates unchanged). Reboot." ;;
hotplug)
  need_root
  case "${2:-}" in
    on) nvram xegfx-disp-hotplug=%01%00%00%00 ;;
    off) nvram -d xegfx-disp-hotplug 2>/dev/null || true ;;
    *) echo "hotplug on|off" >&2; exit 2 ;;
  esac
  nvram xegfx-disp-hotplug 2>/dev/null || echo "xegfx-disp-hotplug unset (connected at boot only)"; echo "Reboot." ;;
agdc)   # X3e: XeGfxAGDC 0.1.1 -- the 0x980 slot table lists the external framebuffer (CoreDisplay display pipe)
  need_root; check_sums
  AG_OLD=dda3c30e4fabee30f983a4db1e4b0ec7e830e3ebe1accda41148ab251b519ad9
  AG_NEW=$(sed -n 's/^\([0-9a-f]\{64\}\)  agdc\/XeGfxAGDC.kext\/Contents\/MacOS\/XeGfxAGDC$/\1/p' "$HERE/SHA256SUMS")
  swap_le XeGfxAGDC "$HERE/agdc/XeGfxAGDC.kext" "$AG_NEW" "$AG_OLD" "$AG_NEW"
  rebuild_aux
  echo "XeGfxAGDC 0.1.1 installed (backup of 0.1 in $SAVE). Reboot with HDMI connected." ;;
agdc-back)
  need_root
  [ -d "$SAVE/XeGfxAGDC.kext" ] || { echo "no saved XeGfxAGDC in $SAVE" >&2; exit 1; }
  rm -rf "$LE/XeGfxAGDC.kext"; ditto --noextattr "$SAVE/XeGfxAGDC.kext" "$LE/XeGfxAGDC.kext"; chown -R root:wheel "$LE/XeGfxAGDC.kext"
  rebuild_aux; echo "XeGfxAGDC $(sha $LE/XeGfxAGDC.kext/Contents/MacOS/XeGfxAGDC | cut -c1-16) back. Reboot." ;;
display-back)   # put back the XeGfxDisplay that 'display' replaced (saved in disp-prev)
  need_root
  [ -d "$SAVE/disp-prev/XeGfxDisplay.kext" ] || { echo "no saved XeGfxDisplay in $SAVE/disp-prev" >&2; exit 1; }
  rm -rf "$LE/XeGfxDisplay.kext"; ditto --noextattr "$SAVE/disp-prev/XeGfxDisplay.kext" "$LE/XeGfxDisplay.kext"; chown -R root:wheel "$LE/XeGfxDisplay.kext"
  rebuild_aux; echo "XeGfxDisplay $(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay | cut -c1-16) back. Reboot." ;;
accel-back)   # put back the accel that 'accel' replaced (saved in x3b-prev)
  need_root
  [ -d "$SAVE/x3b-prev/XeGfxAccel.kext" ] || { echo "no saved accel in $SAVE/x3b-prev" >&2; exit 1; }
  rm -rf "$LE/XeGfxAccel.kext"; ditto --noextattr "$SAVE/x3b-prev/XeGfxAccel.kext" "$LE/XeGfxAccel.kext"; chown -R root:wheel "$LE/XeGfxAccel.kext"
  rebuild_aux; echo "XeGfxAccel $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-16) back. Reboot." ;;
extend)
  need_root
  case "${2:-}" in
    on)
      { [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_NEW" ] || [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_X3A" ] || [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_FC" ]; } && [ "$(sha $LE/XeGfxDisplay.kext/Contents/MacOS/XeGfxDisplay)" = "$DISP_NEW" ] &&
        case "$(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel)" in "$ACC_NEW"|"$ACC_X3A"|"$ACC_GS1"|"$ACC_GS3"|"$ACC_X3C"|"$ACC_X3F"|"$ACC_X3G"|"$ACC_X3H"|"$ACC_X3I"|"$ACC_X3R"|"$ACC_X3J") true;; *) false;; esac || { echo "install core, display and accel first (one per boot)" >&2; exit 1; }
      [ "$(nvram xegfx-disp-ext 2>/dev/null | awk '{print $2}')" = "%01%00%00%00" ] || { echo "needs xegfx-disp-ext=1 (HDMI) set and working first" >&2; exit 1; }
      nvram xegfx-disp-extend=%01%00%00%00 ;;
    off) nvram -d xegfx-disp-extend 2>/dev/null || true ;;
    *) echo "extend on|off" >&2; exit 2 ;;
  esac
  nvram xegfx-disp-extend 2>/dev/null || echo "xegfx-disp-extend unset (mirror)"; echo "Reboot with the HDMI display connected before power-on." ;;
restore)
  need_root
  nvram -d xegfx-disp-extend 2>/dev/null || true
  for n in XeGfxDisplay XeGfxAccel; do
    if [ -d "$SAVE/$n.kext" ]; then rm -rf "$LE/$n.kext"; ditto --noextattr "$SAVE/$n.kext" "$LE/$n.kext"; chown -R root:wheel "$LE/$n.kext"; echo "$n restored"; fi
  done
  if [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_NEW" ] || [ "$(sha $LE/XeGfx.kext/Contents/MacOS/XeGfx)" = "$CORE_X3A" ]; then
    rm -rf "$VSYS_CORE"; ditto "$XF/core/XeGfx.kext" "$VSYS_CORE"
    [ "$(sha "$VSYS_CORE/Contents/MacOS/XeGfx")" = "$CORE_OLD" ] || { echo "extdisp-fix core is not 5b1869b3" >&2; exit 1; }
    bash "$AX/install-video-system.sh" core      # rebuilds the Aux KC with the restored display/accel too
  else
    rebuild_aux
  fi
  echo "xegfx-disp-extend deleted, previous kexts back. Reboot." ;;
*) sed -n 2,10p "$0"; exit 2 ;;
esac
