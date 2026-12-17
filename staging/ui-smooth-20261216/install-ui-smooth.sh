#!/bin/bash
# install-ui-smooth.sh: XeGfxAccel 0.1.23 (X11 shadow scanout, opt-in) / 0.1.22 (X10, failed on hw) over the installed 0.1.21/0.1.22.
#   bash      install-ui-smooth.sh status     installed accel, X10/X11 state and the head-4 frame timeline summary (no sudo)
#   sudo bash install-ui-smooth.sh accel-x12  install XeGfxAccel 0.1.24 (X11 + X12 copy-ahead; X11 OFF until enabled), rebuild Aux KC
#   sudo bash install-ui-smooth.sh x12-off|x12-on   A/B the X12 copy-ahead at runtime (only matters with X11 on)
#   sudo bash install-ui-smooth.sh ws-async-on|ws-async-off  WindowServer async surface uploads (XeMTL conf knob, needs reboot)
#   sudo bash install-ui-smooth.sh capture    during Mission Control: 5 s WindowServer sample + timeline + counters
#   sudo bash install-ui-smooth.sh accel-x11  install XeGfxAccel 0.1.23 (X11 present but OFF until enabled), rebuild Aux KC
#   sudo bash install-ui-smooth.sh x11-on     X11 adaptive now (shadow scanout only during continuous frames; no reboot, lost at reboot)
#   sudo bash install-ui-smooth.sh x11-always X11 on every frame (test only)
#   sudo bash install-ui-smooth.sh x11-off    X11 off now (0.1.21 behaviour)
#   sudo bash install-ui-smooth.sh accel-x10 | on | off   the 0.1.22 X10 build and its switch (X10 auto-disables on this machine: do not use)
#   sudo bash install-ui-smooth.sh back       put XeGfxAccel 0.1.21 (4a61b479, extdisp-extend accel-x9) back, rebuild Aux KC
# Persistent enable after a good test: boot-arg xegfxx11=1 (OpenCore NVRAM boot-args, both OC and OCXE).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
EXT=$HOME/hackintosh/usb/extdisp-extend-20261215
[ -d "$EXT" ] || EXT=/Users/bangmaple/hackintosh/usb/extdisp-extend-20261215
LE=/Library/Extensions
AUX=/Library/KernelCollections/AuxiliaryKernelExtensions.kc
SAVE=/var/db/hp-xegfx-ui-smooth
ACC_X9=4a61b4797a5df4e048d8e450426646ce7f1ba9f78f020e2ef82afbd63f9ca400    # 0.1.21 (installed 12-16)
ACC_X12=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x12\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
CONF=/Library/GPUBundles/xemtl/nvrm610.conf
ACC_X11=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x11\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
ACC_X10=$(sed -n 's/^\([0-9a-f]\{64\}\)  accel-x10\/XeGfxAccel.kext\/Contents\/MacOS\/XeGfxAccel$/\1/p' "$HERE/SHA256SUMS")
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
put() {   # put <staged kext> <want sha> <allowed current sha...>
  local src=$1 want=$2; shift 2
  local dst="$LE/XeGfxAccel.kext" cur ok=0
  [ "$(sha "$src/Contents/MacOS/XeGfxAccel")" = "$want" ] || { echo "$src is not ${want:0:16}" >&2; exit 1; }
  cur=$(sha "$dst/Contents/MacOS/XeGfxAccel")
  for a in "$@"; do [ "$cur" = "$a" ] && ok=1; done
  [ $ok = 1 ] || { echo "installed XeGfxAccel is ${cur:0:16}, not one this step expects; stop" >&2; exit 1; }
  mkdir -p "$SAVE"
  [ -d "$SAVE/XeGfxAccel-${cur:0:8}.kext" ] || { ditto --noextattr "$dst" "$SAVE/XeGfxAccel-${cur:0:8}.kext"; echo "saved XeGfxAccel ${cur:0:8} to $SAVE"; }
  rm -rf "$dst"; ditto --noextattr "$src" "$dst"; chown -R root:wheel "$dst"; chmod -R go-w "$dst"
  codesign --verify "$dst"
}
case "${1:-status}" in
status)
  echo "XeGfxAccel on disk $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-16)  (${ACC_X9:0:8} = 0.1.21, ${ACC_X10:0:8} = 0.1.22 X10, ${ACC_X11:0:8} = 0.1.23 X11, ${ACC_X12:0:8} = 0.1.24 X12)"
  kextstat 2>/dev/null | grep -E 'org.watchthelight.XeGfxAccel ' | awk '{print "loaded:", $6, $7}' || true
  echo "boot-args xegfxx10/x11: $(sysctl -n kern.bootargs | tr ' ' '\n' | grep -E '^xegfxx1[01]=' | tr '\n' ' ' || true)"
  sysctl -n debug.xegfxaccel_x11 2>/dev/null || echo "debug.xegfxaccel_x11 absent (0.1.23+ not loaded)"
  sysctl -n debug.xegfxaccel_x12_on 2>/dev/null | sed 's/^/x12_on = /' || true
  echo "XeMTL conf: $(grep -s XEMTL_ASYNC_SURFACE_UPLOAD $CONF || echo 'no async knob')"
  grep -a 'async surface upload' /private/tmp/xemtl.log 2>/dev/null | grep 'pid '"$(pgrep -x WindowServer)"' ' | tail -1 || true
  sysctl -n debug.xegfxaccel_x10 2>/dev/null || echo "debug.xegfxaccel_x10 absent (0.1.21 or older loaded)"
  sysctl -n debug.xegfxaccel_x10_on 2>/dev/null | sed 's/^/x10_on = /' || true
  sysctl -n debug.nvaccel_iop_xe_tl 2>/dev/null | python3 -I -c '
import sys,statistics as st
L=[l.split() for l in sys.stdin.read().splitlines()[1:] if l.strip()]
R=[r for r in L if len(r)>=10]
def col(i): v=sorted(int(r[i]) for r in R if int(r[i])>=0); return v
for i,n in [(0,"frame gap"),(2,"composite (pop->mark)"),(4,"arm->latch"),(6,"signal->next frame")]:
  v=col(i)
  if v: print("%-22s med %6d us  p90 %6d us  max %6d us  (n=%d)"%(n,st.median(v),v[int(len(v)*.9)],v[-1],len(v)))
print("early-signalled frames:", sum(1 for r in R if r[8]=="1"), "of", len(R), "; surfaces in rotation:", len(set(r[7] for r in R)))
' 2>/dev/null || true ;;
accel-x11)
  need_root; check_sums
  [ -n "$ACC_X11" ] || { echo "accel-x11 not in SHA256SUMS" >&2; exit 1; }
  put "$HERE/accel-x11/XeGfxAccel.kext" "$ACC_X11" "$ACC_X9" "$ACC_X10" "$ACC_X11" "$ACC_X12"
  rebuild_aux
  echo "XeGfxAccel 0.1.23 installed (verify by sha: $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)). X11 is OFF until enabled."
  echo "Reboot, then: sudo bash $0 x11-on   (rollback: sudo bash $0 back)" ;;
accel-x12)
  need_root; check_sums
  [ -n "$ACC_X12" ] || { echo "accel-x12 not in SHA256SUMS" >&2; exit 1; }
  put "$HERE/accel-x12/XeGfxAccel.kext" "$ACC_X12" "$ACC_X9" "$ACC_X10" "$ACC_X11" "$ACC_X12"
  rebuild_aux
  echo "XeGfxAccel 0.1.24 installed (verify by sha: $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)). X11 OFF until enabled; X12 follows X11."
  echo "Reboot, then: sudo bash $0 x11-on   (back to 0.1.23: sudo bash $0 accel-x11; to 0.1.21: back)" ;;
x12-on|x12-off)
  need_root
  sysctl -n debug.xegfxaccel_x12_on >/dev/null 2>&1 || { echo "0.1.24 is not loaded" >&2; exit 1; }
  sysctl debug.xegfxaccel_x12_on=$([ "$1" = x12-on ] && echo 1 || echo 0); sysctl -n debug.xegfxaccel_x11 ;;
ws-async-on)
  need_root
  [ -d /Library/GPUBundles/xemtl ] || { echo "no /Library/GPUBundles/xemtl" >&2; exit 1; }
  if [ -f "$CONF" ]; then cp -p "$CONF" "$CONF.ui-smooth-bak"; grep -v '^XEMTL_ASYNC_SURFACE_UPLOAD=' "$CONF.ui-smooth-bak" > "$CONF"; fi
  echo "XEMTL_ASYNC_SURFACE_UPLOAD=1" >> "$CONF"; chown root:wheel "$CONF"; chmod 644 "$CONF"
  echo "$CONF:"; cat "$CONF"; echo "Reboot (WindowServer reads it once at start; logout does not restart WindowServer here)."
  echo "After reboot: grep 'async surface upload' /private/tmp/xemtl.log | tail -3   (WindowServer pid should say ON)" ;;
ws-async-off)
  need_root
  if [ -f "$CONF" ]; then grep -v '^XEMTL_ASYNC_SURFACE_UPLOAD=' "$CONF" > "$CONF.tmp" || true; if [ -s "$CONF.tmp" ]; then mv "$CONF.tmp" "$CONF"; else rm -f "$CONF.tmp" "$CONF"; fi; fi
  echo "async knob removed ($( [ -f "$CONF" ] && echo "$CONF kept with other knobs" || echo "$CONF deleted")). Reboot." ;;
capture)
  need_root
  U=${SUDO_USER:-$(stat -f %Su "$HERE")}; D="$HERE/capture-$(date +%Y%m%d-%H%M%S)"; mkdir -p "$D"
  echo "Start Mission Control / scrolling NOW; capturing 6 s ..."
  (for i in $(seq 1 12); do sysctl -n debug.xegfx_gt; sleep 0.5; done) > "$D/gt.txt" &
  sample WindowServer 5 -file "$D/windowserver.sample.txt" >/dev/null 2>&1 || echo "sample failed" > "$D/windowserver.sample.txt"
  wait
  sysctl -n debug.nvaccel_iop_xe_tl > "$D/timeline.txt" 2>/dev/null || true
  for k in xegfxaccel_x11 xegfxaccel_x12_on xegfxaccel_x10 xegfxaccel_x3; do echo "$k: $(sysctl -n debug.$k 2>/dev/null)"; done > "$D/counters.txt"
  top -l 2 -s 1 -o cpu -n 8 -stats pid,command,cpu > "$D/top.txt" 2>/dev/null || true
  grep -a 'cw census' /private/tmp/xemtl.log 2>/dev/null | tail -5 > "$D/xemtl-census.txt" || true
  chown -R "$U" "$D"; echo "saved $D" ;;
x11-on|x11-always|x11-off)
  need_root
  sysctl -n debug.xegfxaccel_x11 >/dev/null 2>&1 || { echo "0.1.23 is not loaded (reboot after accel-x11)" >&2; exit 1; }
  case "$1" in x11-on) v=1;; x11-always) v=2;; *) v=0;; esac
  sysctl debug.xegfxaccel_x11_on=$v; sysctl -n debug.xegfxaccel_x11 ;;
accel-x10)
  need_root; check_sums
  [ -n "$ACC_X10" ] || { echo "accel-x10 not in SHA256SUMS" >&2; exit 1; }
  put "$HERE/accel-x10/XeGfxAccel.kext" "$ACC_X10" "$ACC_X9" "$ACC_X10" "$ACC_X11"
  rebuild_aux
  echo "XeGfxAccel 0.1.22 installed (verify by sha: $(sha $LE/XeGfxAccel.kext/Contents/MacOS/XeGfxAccel | cut -c1-8)). X10 is OFF until enabled."
  echo "Reboot, then: sudo bash $0 on   (rollback: sudo bash $0 back)" ;;
on)
  need_root
  sysctl -n debug.xegfxaccel_x10 >/dev/null 2>&1 || { echo "0.1.22 is not loaded (reboot after accel-x10)" >&2; exit 1; }
  sysctl debug.xegfxaccel_x10_on=1; sysctl -n debug.xegfxaccel_x10 ;;
off)
  need_root
  sysctl debug.xegfxaccel_x10_on=0; sysctl -n debug.xegfxaccel_x10 ;;
back)
  need_root
  src="$SAVE/XeGfxAccel-${ACC_X9:0:8}.kext"; [ -d "$src" ] || src="$EXT/accel-x9/XeGfxAccel.kext"
  put "$src" "$ACC_X9" "$ACC_X10" "$ACC_X11" "$ACC_X12" "$ACC_X9"
  rebuild_aux
  echo "XeGfxAccel 0.1.21 back. Remove boot-args xegfxx10/xegfxx11 if you added them. Reboot." ;;
*) echo "usage: $0 status|accel-x12|x12-on|x12-off|ws-async-on|ws-async-off|capture|accel-x11|x11-on|x11-always|x11-off|accel-x10|on|off|back" >&2; exit 2 ;;
esac
