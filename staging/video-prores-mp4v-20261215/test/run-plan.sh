#!/bin/bash
# run-plan.sh <step>: ordered test plan for the ProRes (Vulkan compute) / MPEG-4 Part 2 (CPU) VT decoders. Run as your
# user (no sudo); installs nothing. Outputs to ~/video-prores-mp4v-tests/. Stops on the first failure.
#   p0  IN-PROCESS, nothing installed: gate/load/registry tests, then every clip through VideoToolbox with the staged library
#       registered in the test process only (ProRes on the GPU and on the CPU vs Apple's decoder; MPEG-4 vs FFmpeg's
#       reference and vs Apple's; hand-over to Apple's decoders). GPU work: ProRes compute shaders (render GT).
#   p1  after 'files' (flags off): vtcheck2 unchanged vs p0, no xevtcompute log line, system decode = Apple's
#   p2  after 'flag mp4v on' (prores flags may be on): a Metal client (as every player app) decodes MPEG-4 SP/ASP with ours,
#       HW=YES, bit-exact with FFmpeg; vtcheck2 -metal MPEG-4 YES. A plain non-Metal process is shown for information.
#   p3  after 'flag prores on': vtcheck2 -metal ProRes422 YES; Metal client ProRes = ours (HW=YES)
#   p4  after 'flag prores-swslots on': INFORMATIONAL (out-of-process software-slot takeover, see README)
#   p5  after 'core' + 'nvram-prores on' + reboot: nub key; vtcheck2 (plain) ProRes422 YES; hardware-required system decode
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
B="$HERE/build"; L="$HERE/lib/libxevtcompute.dylib"; ML="$HERE/lib/libintelxeav1dec.dylib"
VT2="$HOME/hackintosh/tools/vtcheck/vtcheck2"
GB=/Library/GPUBundles/xemtl
OUT=${OUT:-$HOME/video-prores-mp4v-tests}; C="$OUT/clips"; mkdir -p "$OUT" "$C"
die() { echo "STOP: $*"; kl 3m; exit 1; }
kl() { echo "-- XeGfx kernel log (last ${1:-3m}):"; /usr/bin/log show --last "${1:-3m}" --style compact --predicate 'sender == "XeGfx"' 2>/dev/null |
       grep -i -E "hang|reset|wedged|fault|timeout|banned|error|idr_remove|refused" | tail -15; }
klcheck() { local k; k=$(kl 3m | tail -n +2); [ -z "$k" ] || { echo "$k"; die "suspicious XeGfx kernel messages (above)"; }; }
xlog() { /usr/bin/log show --last "${1:-3m}" --style compact --predicate 'subsystem == "io.hackintosh.xevtcompute"' 2>/dev/null | grep -v -E '^(Timestamp|Filtering)' | tail -${2:-20}; }
xlog_sys() { xlog "$@" | grep -v -E ' (xeccheck|hooktest|whereis|loadtest-compute)\['; }   # without the plan's own test tools
has() { [ -e "$GB/$1" ]; }
want() { for f in enable-vt-prores enable-vt-prores-swslots enable-vt-prores-cpu enable-vt-mp4v; do
           on=0; for w in "$@"; do [ "$w" = "$f" ] && on=1; done
           if [ $on = 1 ]; then has "$f" || die "$f must be ON"; else has "$f" && die "$f must be OFF"; fi; done; return 0; }
st() { bash "$HERE/install-video-prores-mp4v.sh" status; }
installed() { st | grep -q 'libintelxeav1dec.dylib .*(prores-mp4v' && st | grep -q 'libxevtcompute.dylib .*(expected)' || die "run 'sudo bash install-video-prores-mp4v.sh files' first"; }
fresh_xpc() { killall VTDecoderXPCService 2>/dev/null; sleep 1; }
x() { "$B/xeccheck" "$L" "$@" 2>&1 | grep -v 'shader cache'; }
pass() { local o; o=$(x "$@"); echo "$o" | grep -E 'RESULT|apple:|by path|SYSTEM|reference'; echo "$o" | grep -q 'RESULT PASS' || die "xeccheck $*"; }
clips() {
  [ -x "$B/xeccheck" ] || sh "$HERE/test/build-tests.sh" || die "build-tests"
  for c in apcn apch apcs apco ap4h ap4x; do [ -f "$C/$c-1080.mov" ] || "$B/mkprores" "$C/$c-1080.mov" $c 1920x1080 12 >/dev/null; done
  [ -f "$C/ap4h-alpha-1080.mov" ] || "$B/mkprores" "$C/ap4h-alpha-1080.mov" ap4h 1920x1080 12 alpha >/dev/null
  [ -f "$C/ap4x-alpha-odd.mov" ] || "$B/mkprores" "$C/ap4x-alpha-odd.mov" ap4x 1278x718 8 alpha >/dev/null
  [ -f "$C/apcn-odd.mov" ] || "$B/mkprores" "$C/apcn-odd.mov" apcn 1001x563 8 >/dev/null
  [ -f "$C/apch-4k.mov" ] || "$B/mkprores" "$C/apch-4k.mov" apch 3840x2160 24 >/dev/null
  for s in 1080:1920x1080 576:720x576; do [ -f "$C/prores-il-${s%%:*}.mov" ] || "$B/ffclip" "$C/prores-il-${s%%:*}.mov" prores-il ${s#*:} 8 >/dev/null 2>&1; done
  for k in mp4v-sp mp4v-asp mp4v-inband mp4v-il; do [ -f "$C/$k-576.mov" ] || "$B/ffclip" "$C/$k-576.mov" $k 720x576 60 >/dev/null; done
  [ -f "$C/mp4v-asp-1080.mov" ] || "$B/ffclip" "$C/mp4v-asp-1080.mov" mp4v-asp 1920x1080 60 >/dev/null
  [ -f "$C/mp4v-asp-odd.mov" ] || "$B/ffclip" "$C/mp4v-asp-odd.mov" mp4v-asp 638x358 30 >/dev/null
}
PRORES="apcn-1080 apch-1080 apcs-1080 apco-1080 ap4h-1080 ap4x-1080 ap4h-alpha-1080 ap4x-alpha-odd apcn-odd apch-4k prores-il-1080 prores-il-576"
MP4V="mp4v-sp-576 mp4v-asp-576 mp4v-inband-576 mp4v-il-576 mp4v-asp-1080 mp4v-asp-odd"
u=$(st | sed -n 's/^running XeGfx core: \([^ ]*\).*/\1/p')
case "$u" in 1E77768F-22D1-31E6-B5B7-4D53449BDA32|92AAC3DA-EB75-3788-A05E-F4FC09B6CE63|47C81B70-64A3-344B-A2B1-D3333C69A4CA) ;; *) echo "running core $u: refusing"; exit 3;; esac
S=${1:-}
exec > >(tee "$OUT/$S.txt") 2>&1
case "$S" in
p0) clips
    (cd "$HERE" && shasum -a 256 -c SHA256SUMS --quiet) || die "SHA256SUMS"
    "$B/gatetest-compute" | tail -1 | grep -q '^52/52 passed' || die "gatetest-compute"; echo "gatetest-compute 52/52"
    if has enable-vt-prores || has enable-vt-mp4v; then echo "(loadtest skipped: a flag of this bundle is on)"; else
      XEJPEG_OFF=1 INTELXE_NO_VENC=1 "$B/loadtest-compute" "$ML" || die "loadtest-compute"; fi
    "$B/hooktest" "$L" 2>&1 | grep -v 'shader cache' | tail -1 | grep -q '3 (second pass 3' || die "hooktest"; echo "hooktest: 3 registry items (this process only)"
    "$B/abprobe" 2>&1 | grep -q -- '-> 45, object 0x0' || die "Apple's Afterburner factory did not fail cleanly"; echo "abprobe: Afterburner factory fails cleanly (45) without a card"
    for c in $PRORES; do echo "== $c (GPU where safe)"; pass "$C/$c.mov"; echo "== $c (CPU)"; XEPRORES_CPU=1 pass "$C/$c.mov"; done
    for c in $MP4V; do echo "== $c vs FFmpeg"; XECCHECK_REF=ffmpeg XECCHECK_MIN_PSNR=999 pass "$C/$c.mov" y420; done
    echo "== mp4v-sp-576 vs Apple"; pass "$C/mp4v-sp-576.mov" y420
    for c in apch-1080 ap4h-alpha-1080 mp4v-sp-576; do echo "== hand-over $c"; XEC_TEST_HANDOVER=1 XECCHECK_EXPECT_SW=1 XECCHECK_MIN_PSNR=999 pass "$C/$c.mov"; done
    "$VT2" > "$OUT/p0-vtcheck2.txt" 2>&1; "$VT2" -metal > "$OUT/p0-vtcheck2-metal.txt" 2>&1
    grep -E '^  (ProRes422|MPEG-4) ' "$OUT/p0-vtcheck2.txt"; klcheck; echo "p0 PASS" ;;
p1) installed; want; fresh_xpc; clips
    "$VT2" > "$OUT/p1-vtcheck2.txt" 2>&1
    sel() { grep -E '^  (H.264|HEVC|HEVC\+alpha|VP9|AV1|JPEG|ProRes422|MPEG-2|MPEG-4) +(YES|no)$|decode \(' "$1" | sed 's/ (error seen)//'; }
    [ -f "$OUT/p0-vtcheck2.txt" ] || die "run p0 first"
    diff <(sel "$OUT/p0-vtcheck2.txt") <(sel "$OUT/p1-vtcheck2.txt") || die "vtcheck2 differs from p0 with every flag off"
    XECCHECK_SYSTEM=default XECCHECK_EXPECT_SW=1 XECCHECK_MIN_PSNR=999 pass "$C/apch-1080.mov"      # Apple's, bit-exact with Apple in-process
    XECCHECK_SYSTEM=default XECCHECK_EXPECT_SW=1 XECCHECK_MIN_PSNR=40 pass "$C/mp4v-sp-576.mov" y420  # Apple's (45.9 dB vs FFmpeg)
    l=$(xlog_sys 3m); [ -z "$l" ] || { echo "$l"; die "xevtcompute ran with every flag off"; }; klcheck; echo "p1 PASS" ;;
p2) installed; has enable-vt-mp4v || die "flag mp4v must be on"; fresh_xpc; clips   # the prores flags may be on or off
    # Real players create a Metal device (XeMTLDriver loads libintelxeav1dec -> chain -> in-process registration), so the
    # authoritative check is a Metal client: ours, HW=YES, bit-exact with FFmpeg (Apple's decoder refuses ASP).
    for c in $MP4V; do echo "== Metal client $c"; XECCHECK_METAL=1 XECCHECK_SYSTEM=default XECCHECK_MIN_PSNR=999 pass "$C/$c.mov" y420; done
    # Informational: a process that never touches Metal or hardware decode gets a fresh per-client VTDecoderXPCService
    # that never loads libintelxeav1dec, so it keeps Apple's software decoder (45.9 dB vs FFmpeg = Apple's; ASP: -8969).
    echo "== plain non-Metal process (informational)"; XECCHECK_SYSTEM=default XECCHECK_EXPECT_SW=1 XECCHECK_MIN_PSNR=40 x "$C/mp4v-sp-576.mov" y420 | grep -E 'RESULT|apple:'
    xlog 3m 200 | grep -q 'xemp4v: session .* done' || die "no xemp4v session in the log"
    xlog 3m 40 | grep -E 'registry items|xemp4v: session' | tail -6
    "$VT2" -metal > "$OUT/p2-vtcheck2-metal.txt" 2>&1; grep -E '^  MPEG-4 ' "$OUT/p2-vtcheck2-metal.txt"
    grep -q '^  MPEG-4 *YES' "$OUT/p2-vtcheck2-metal.txt" || die "vtcheck2 -metal: MPEG-4 not YES"; klcheck; echo "p2 PASS" ;;
p3) installed; has enable-vt-prores || die "flag prores must be on"; fresh_xpc; clips
    "$VT2" -metal > "$OUT/p3-vtcheck2-metal.txt" 2>&1; grep -E '^  ProRes422 ' "$OUT/p3-vtcheck2-metal.txt"
    grep -q '^  ProRes422 *YES' "$OUT/p3-vtcheck2-metal.txt" || die "vtcheck2 -metal: ProRes422 not YES"
    for c in apch-1080 ap4h-alpha-1080 apcn-odd; do echo "== Metal client $c"; XECCHECK_METAL=1 XECCHECK_SYSTEM=default XECCHECK_MIN_PSNR=60 pass "$C/$c.mov"; done
    if ! has enable-vt-prores-swslots && ! ioreg -w0 -r -n IntelAccelerator -l 2>/dev/null | grep -q IOAfterburnerProResDecode; then
      echo "== plain process (informational: Apple's decoder or ours, depending on whether this client loaded Metal)"
      XECCHECK_SYSTEM=default XECCHECK_EXPECT_SW=1 XECCHECK_MIN_PSNR=60 x "$C/apch-1080.mov" | grep -E 'RESULT|apple:'; fi
    klcheck; echo "p3 PASS" ;;
p4) installed; has enable-vt-prores-swslots || die "flag prores-swslots must be on"; fresh_xpc; clips
    # INFORMATIONAL. The software-slot takeover only acts in VTDecoderXPCService instances that loaded libintelxeav1dec
    # (one per client; it happens when that client's service set up a hardware decoder / Metal device). Clients that
    # created a Metal device already use ours in-process (p3). Bit-exact with Apple = Apple's decoder; about 70 dB = ours.
    for c in apch-1080 ap4h-alpha-1080; do echo "== plain process $c"; XECCHECK_SYSTEM=default XECCHECK_EXPECT_SW=1 XECCHECK_MIN_PSNR=60 x "$C/$c.mov" | grep -E 'RESULT|apple:'; done
    xlog_sys 5m 200 | grep -E 'VTDecoderXPCService.*(xeprores: session|registry items)' | tail -8; klcheck; echo "p4 done (informational)" ;;
p5) installed; has enable-vt-prores || die "flag prores must be on"
    ioreg -w0 -r -n IntelAccelerator -l 2>/dev/null | grep -q IOAfterburnerProResDecode || die "the VT nub has no IOAfterburnerProResDecode (core + nvram-prores on + reboot)"
    fresh_xpc; clips
    "$VT2" > "$OUT/p5-vtcheck2.txt" 2>&1; grep -E '^  ProRes422 ' "$OUT/p5-vtcheck2.txt"
    grep -q '^  ProRes422 *YES' "$OUT/p5-vtcheck2.txt" || die "vtcheck2: ProRes422 not YES system-wide"
    for c in apch-1080 ap4x-1080 ap4h-alpha-1080 apcn-odd; do echo "== system HW-required $c"; XECCHECK_SYSTEM=require XECCHECK_MIN_PSNR=60 pass "$C/$c.mov"; done
    for c in apch-1080 ap4h-alpha-1080; do echo "== Metal client HW-required $c"; XECCHECK_METAL=1 XECCHECK_SYSTEM=require XECCHECK_MIN_PSNR=60 pass "$C/$c.mov"; done
    xlog 5m 200 | grep -E 'xeprores: session|registry items' | tail -6; klcheck; echo "p5 PASS" ;;
*) sed -n 2,13p "$0"; exit 2 ;;
esac
