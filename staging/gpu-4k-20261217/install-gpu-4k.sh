#!/bin/bash
# install-gpu-4k.sh: per-head GPU/scan-out readout, a capture for 4K tests, the 4K composite bench, and the one
# zero-build lever found (XeMTL compressed scan-out opt-in for the internal panel).  Nothing here installs a kext.
#   bash      install-gpu-4k.sh status            per head: mode, link (lanes x rate, DSC, headroom), layout, flips/copies/fps,
#                                                  Tile4/CCS counters, X11, page-off, GT clock + limit (no sudo)
#   bash      install-gpu-4k.sh capture [s] [tag] capture-<time>-<tag>/ while you run the test load (default 12 s).  No sudo needed;
#                                                  with sudo it also takes a 5 s `sample WindowServer` (never spindump)
#   bash      install-gpu-4k.sh bench [secs]      fresh-process 4K composite bench (tools/gpu4kbench), result in measurements/
#   sudo bash install-gpu-4k.sh ccs-on            create /Library/GPUBundles/.xemtl-ccs (compressed scan-out, internal panel only); reboot
#   sudo bash install-gpu-4k.sh ccs-off           remove it; reboot
# Runtime kill switches for ccs-on (no reboot): sudo touch /private/tmp/xemtl-no-ccs  (then ccs-off + reboot); accel side: sudo sysctl debug.xegfxaccel_iop_xe_ccs=0
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
FLAG=/Library/GPUBundles/.xemtl-ccs
need_root() { [ "$(id -u)" -eq 0 ] || { echo "Run with sudo" >&2; exit 1; }; }
rd() { sysctl -n "$1" 2>/dev/null || echo "($1 absent)"; }   # named sysctls only: never enumerate debug.*

heads() {
  echo "== displays (system_profiler)"
  system_profiler SPDisplaysDataType 2>/dev/null | grep -E '^        [^ ].*:$|Resolution|Looks like|Connection Type|Main Display' | sed 's/^ *//' || true
  echo "== pipes (i915 state, newest per pipe) and link headroom"
  rd debug.xegfx_disp | python3 -I -c '
import sys,re
last={}
for l in sys.stdin:
    m=re.search(r"crtc pipe ([A-D]) active (\d) (\d+)x(\d+) clock (\d+) kHz bpp (\d+) port_clock (\d+) lanes (\d+) dsc (\d+) outputs (0x[0-9a-f]+)",l)
    if m: last[m.group(1)]=m.groups()
    d=re.search(r"(committed .*ddb [0-9.]+|ddb \d+\.\.\d+|psr \d+)",l)
for p,(_,act,w,h,clk,bpp,pc,ln,dsc,out) in sorted(last.items()):
    if act!="1": print("pipe %s off"%p); continue
    o=int(out,16); kind="eDP" if o&0x100 else "HDMI" if o&0x40 else "DP" if o&0x80 else out
    need=int(clk)*int(bpp)/1e6   # Gbit/s of pixel data
    if kind in("DP","eDP"):
        have=int(pc)*8*int(ln)/1e6   # 8b/10b: port_clock kHz x 8 bit per lane (UHBR not expected here)
        print("pipe %s %s %sx%s pixel clock %.2f MHz, %s bpp: needs %.2f Gbit/s; link %d lane(s) x %.2f Gbit/s = %.2f Gbit/s (%.0f %% used), DSC %s"%(p,kind,w,h,int(clk)/1e3,bpp,need,int(ln),int(pc)*10/1e6,have,100*need/have if have else 0,dsc))
    else:
        print("pipe %s %s %sx%s pixel clock %.2f MHz, %s bpp, TMDS %.2f MHz, DSC %s"%(p,kind,w,h,int(clk)/1e3,bpp,int(pc)/1e3,dsc))
' || true
  rd debug.xegfx_disp | grep -E 'committed .*ddb|layout (Tile4|linear)|A1 setPlane' | tail -3 | sed 's/^/  /'
  echo "== scan-out layout and paths"
  echo "Tile4: on $(rd debug.xegfxaccel_iop_xe_tile4), plane A layout $(rd debug.xegfxaccel_iop_xe_tile4_plane) (0 linear 1 Tile4 2 Tile4+CCS), frames $(rd debug.xegfxaccel_iop_xe_tile4_frames) of $(rd debug.xegfxaccel_iop_xe_flips) head-4 flips, switches $(rd debug.xegfxaccel_iop_xe_tile4_switches), fail $(rd debug.xegfxaccel_iop_xe_tile4_fail)"
  echo "CCS: on $(rd debug.xegfxaccel_iop_xe_ccs), frames $(rd debug.xegfxaccel_iop_xe_ccs_frames); opt-in flag $([ -e $FLAG ] && echo PRESENT || echo absent)"
  echo "heads 5/6 (external): $(rd debug.xegfxaccel_x3 | sed 's/.*X5 zero-copy/X5 zero-copy/')"
  echo "X11/X12 (head 4): $(rd debug.xegfxaccel_x11)"
  rd debug.xegfxaccel_x13 | head -1 | sed 's/^/X13: /'
  echo "page-off: $(rd debug.nvaccel_iop_xe_po | head -1)"
  echo "== GT"
  echo "$(rd debug.xegfx_gt)"
  rd debug.xegfxaccel_gpu_sensors_status | grep -o 'util [0-9]* %\|msr package [0-9]* C\|X7 GT limit.*' | tr '\n' ' '; echo
}

case "${1:-status}" in
status) heads ;;
capture)
  S=${2:-12}; TAG=${3:-run}; U=${SUDO_USER:-$(id -un)}
  D="$HERE/capture-$(date +%Y%m%d-%H%M%S)-$TAG"; mkdir -p "$D"
  heads > "$D/before.txt" 2>&1
  T0=$(date '+%Y-%m-%d %H:%M:%S')
  echo "Run the test load NOW (LG 4K video / Mission Control / window drag); capturing ${S} s ..."
  (n=$((S*4)); for i in $(seq 1 $n); do echo "$(date +%T.%N | cut -c1-12) $(rd debug.xegfx_gt) | $(rd debug.xegfxaccel_gpu_sensors_status | grep -o 'util [0-9]* %\|msr package [0-9]* C\|now: [^|]*' | tr '\n' ' ')"; sleep 0.25; done) > "$D/gt.txt" &
  GTP=$!
  (n=$((S/2)); for i in $(seq 1 $n); do echo "$(date +%T) $(rd debug.xegfxaccel_x3 | sed 's/.*X5 zero-copy/X5/')"; sleep 2; done) > "$D/x3-per-2s.txt" &
  X3P=$!
  if [ "$(id -u)" -eq 0 ]; then sample WindowServer 5 -file "$D/windowserver.sample.txt" >/dev/null 2>&1 || echo "sample failed" > "$D/windowserver.sample.txt"; fi
  ps -M -p "$(pgrep -x WindowServer)" > "$D/ws-threads-mid.txt" 2>/dev/null || true
  wait $GTP $X3P
  rd debug.nvaccel_iop_xe_tl > "$D/timeline.txt"
  rd debug.nvaccel_iop_xe_po > "$D/pageoff.txt"
  heads > "$D/after.txt" 2>&1
  top -l 2 -s 1 -o cpu -n 10 -stats pid,command,cpu > "$D/top.txt" 2>/dev/null || true
  log show --style compact --start "$T0" --predicate 'senderImagePath CONTAINS "XeGfx"' 2>/dev/null \
    | grep -E 'X3h|X5:|X8:|X9|X13|underrun|Tile4|CCS|ccs|layout|pmdemand|QGV|bw:|arming anyway' | tail -400 > "$D/kernel.txt" || true
  grep -a 'cw census' /private/tmp/xemtl.log 2>/dev/null | tail -8 > "$D/xemtl-census.txt" || true
  TL=$HOME/hackintosh/usb/hidpi-perf-20261216/tools/tlclass.py
  [ -f "$TL" ] && python3 -I "$TL" "$D/timeline.txt" > "$D/timeline-summary.txt" 2>&1 || true
  sed -E -i '' 's/([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}/xx:xx:xx:xx:xx:xx/g' "$D"/*.txt 2>/dev/null || true
  [ "$(id -u)" -eq 0 ] && chown -R "$U" "$D"
  echo "saved $D"; cat "$D/after.txt" ;;
bench)
  B="$HERE/tools/gpu4kbench"; [ -x "$B" ] || { echo "build: cd tools && clang -fobjc-arc -O2 -o gpu4kbench gpu4kbench.m -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo -framework IOKit" >&2; exit 1; }
  O="$HERE/measurements/gpu4kbench-$(date +%Y%m%d-%H%M%S).txt"; "$B" "${2:-4}" 2>/dev/null | tee "$O"; echo "saved $O" ;;
ccs-on)
  need_root
  sha=$(shasum -a 256 /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver | cut -c1-8)
  strings -a /Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver | grep -q '^/Library/GPUBundles/.xemtl-ccs$' \
    || { echo "installed XeMTLDriver ($sha) has no .xemtl-ccs switch; stop" >&2; exit 1; }
  [ "$(sysctl -n debug.xegfxaccel_iop_xe_ccs 2>/dev/null)" = 1 ] || { echo "accel compressed scan-out is off (debug.xegfxaccel_iop_xe_ccs != 1); stop" >&2; exit 1; }
  touch "$FLAG"; echo "flag created ($FLAG, XeMTL $sha). Reboot (WindowServer reads it once at start; logout is not enough)." ;;
ccs-off)
  need_root; rm -f "$FLAG"; echo "flag removed. Reboot." ;;
*) sed -n '2,12p' "$0"; exit 2 ;;
esac
