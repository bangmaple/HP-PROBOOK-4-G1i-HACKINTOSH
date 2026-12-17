#!/bin/bash
# run-plan.sh <step>: the merged, ordered test plan (least risky first). Run as your user (no sudo); installs nothing.
# Each step checks that the install state is what it expects, runs the tests, and exits non-zero on the first failure.
# Precondition for every step: the running XeGfx core is core-idrfix (1E77768F-...) or the integrated core (92AAC3DA-...).
#   0        baseline BEFORE 'files' (374d286a installed): vtcheck2 + vtcheck2-default saved for step 2
#   1        encode, in-process only (staged files, nothing installed)          video-encode run-e2e.sh inproc
#   2        after 'files' (all flags off): nothing new may be active            vtcheck2 unchanged, run-e2e.sh system-off
#   3        after 'flag venc on'                                                run-e2e.sh system, vtcheck2 encoder list
#   4-pre    before 'flag jpeg on': MFX JPEG raw + in-process VT harness        video-jpeg run-after-fixed-core.sh pre jpeg-raw jpeg-vt
#   4        after 'flag jpeg on'                                                vtcheck2 -metal JPEG, xejpeg log
#   5-pre    before 'flag mpeg2 on': first MFX MPEG-2 submissions               run-after-fixed-core.sh mpeg2-ref mpeg2-raw mpeg2-vt
#   5        after 'flag mpeg2 on'                                               xejpeg log
#   6-pre    before 'flag venc-av1 on'                                           run-e2e.sh av1
#   6        after 'flag venc-av1 on'                                            run-e2e.sh system (adds AV1)
#   7        after 'core' + 'nvram-jpeg on' + reboot                             nub key, vtcheck2 JPEG HW-required
set -u
HERE="$(cd "$(dirname "$0")/.." && pwd)"
USB="$(cd "$HERE/.." && pwd)"
ENCT="$USB/video-encode-20261215/test/run-e2e.sh"
JPGT="$USB/video-jpeg-20261215/tests/run-after-fixed-core.sh"
VT2="$HOME/hackintosh/tools/vtcheck/vtcheck2"; VT2D="$HERE/build/vtcheck2-default"
GB=/Library/GPUBundles/xemtl
OUT=${OUT:-$HOME/video-integrated-tests}; mkdir -p "$OUT"
die() { echo "STOP: $*"; kl 3m; exit 1; }
kl() { echo "-- XeGfx kernel log (last ${1:-3m}):"; /usr/bin/log show --last "${1:-3m}" --style compact --predicate 'sender == "XeGfx"' 2>/dev/null |
       grep -i -E "hang|reset|wedged|fault|timeout|banned|error|idr_remove|refused" | tail -15; }
klcheck() { local k; k=$(kl 3m | tail -n +2); [ -z "$k" ] || { echo "$k"; die "suspicious XeGfx kernel messages (above)"; }; }
ulog() { /usr/bin/log show --last "${2:-5m}" --style compact --predicate "$1" 2>/dev/null | grep -v -E '^(Timestamp|Filtering)' | tail -20; }
has() { [ -e "$GB/$1" ]; }
want_flags() {   # want_flags <flags that must be ON...>: every other bundle flag must be off
  for f in enable-venc enable-venc-av1 enable-vt-jpeg enable-vt-jpeg-swslots enable-vt-mpeg2; do
    on=0; for w in "$@"; do [ "$w" = "$f" ] && on=1; done
    if [ $on = 1 ]; then has "$f" || die "$f must be ON for this step"; else has "$f" && die "$f must be OFF for this step"; fi
  done; return 0
}
files_installed() { bash "$HERE/install-video-integrated.sh" status | grep -q 'libintelxeav1dec.dylib .*(integrated)' || die "run 'sudo bash install-video-integrated.sh files' first"; }
fresh_xpc() { killall VTDecoderXPCService 2>/dev/null; sleep 1; }
u=$(bash "$HERE/install-video-integrated.sh" status | sed -n 's/^running XeGfx core: \([^ ]*\).*/\1/p')
case "$u" in 1E77768F-22D1-31E6-B5B7-4D53449BDA32|92AAC3DA-EB75-3788-A05E-F4FC09B6CE63) ;; *) echo "running core $u is not core-idrfix/integrated: refusing"; exit 3;; esac
S=${1:-}
case "$S" in
0)  bash "$HERE/install-video-integrated.sh" status | grep -q 'libintelxeav1dec.dylib .*(374d286a' || die "step 0 is for the 374d286a state"
    fresh_xpc; "$VT2" | tee "$OUT/0-vtcheck2.txt"; "$VT2D" | tee "$OUT/0-vtcheck2-default.txt"; klcheck ;;
1)  want_flags; bash "$ENCT" inproc || die "encode inproc"; klcheck ;;
2)  files_installed; want_flags; fresh_xpc
    "$VT2" | tee "$OUT/2-vtcheck2.txt"
    "$VT2D" | tee "$OUT/2-vtcheck2-default.txt"
    [ -f "$OUT/0-vtcheck2.txt" ] || die "no baseline: run step 0 before 'files'"
    sel() { grep -E '^  (H.264|HEVC|HEVC\+alpha|VP9|AV1|JPEG|ProRes422|MPEG-2|MPEG-4) +(YES|no)$|decode \(' "$1" | sed 's/ (error seen)//'; }
    diff <(sel "$OUT/0-vtcheck2.txt") <(sel "$OUT/2-vtcheck2.txt") || die "vtcheck2 decode results differ from the step-0 baseline"
    diff <(sel "$OUT/0-vtcheck2-default.txt") <(sel "$OUT/2-vtcheck2-default.txt") || die "vtcheck2-default decode results differ from the baseline"
    grep -q 'intelxe' "$OUT/2-vtcheck2.txt" && die "an IntelXe encoder is listed with every flag off"
    bash "$ENCT" system-off || die "encode system-off"
    l=$(ulog 'subsystem == "io.github.yusufklncc.intelxe.venc" OR subsystem == "io.hackintosh.xejpeg"' 3m)
    [ -z "$l" ] || { echo "$l"; die "venc/xejpeg code ran with every flag off"; }
    ulog 'subsystem == "com.hp.xegfx" AND category == "vtoop"' 3m; klcheck ;;
3)  files_installed; want_flags enable-venc; fresh_xpc
    bash "$ENCT" system || die "encode system"
    "$VT2" | tee "$OUT/3-vtcheck2.txt"; "$VT2" -metal | tee "$OUT/3-vtcheck2-metal.txt"
    ulog 'subsystem == "io.github.yusufklncc.intelxe.venc"' 5m; klcheck ;;
4-pre) (cd "$(dirname "$JPGT")/.." && sh "$JPGT" pre && sh "$JPGT" jpeg-raw && sh "$JPGT" jpeg-vt) || die "jpeg pre-tests"; klcheck ;;
4)  files_installed; has enable-vt-jpeg || die "flag jpeg must be on"; has enable-vt-mpeg2 && die "mpeg2 must still be off"; fresh_xpc
    "$VT2" -metal | tee "$OUT/4-vtcheck2-metal.txt"
    grep -q 'JPEG  decode (HW-required): .*frames, decoder HW=YES' "$OUT/4-vtcheck2-metal.txt" || echo "NOTE: JPEG HW-required not yet YES in-process (check the xejpeg log below)"
    ulog 'subsystem == "io.hackintosh.xejpeg"' 5m; klcheck ;;
5-pre) (cd "$(dirname "$JPGT")/.." && sh "$JPGT" mpeg2-ref && sh "$JPGT" mpeg2-raw && sh "$JPGT" mpeg2-vt) || die "mpeg2 pre-tests"; klcheck ;;
5)  files_installed; has enable-vt-mpeg2 || die "flag mpeg2 must be on"; fresh_xpc
    "$VT2" -metal | tee "$OUT/5-vtcheck2-metal.txt"   # 'MPEG-2: no' stays no by design (no Apple HW MPEG-2 item)
    ulog 'subsystem == "io.hackintosh.xejpeg"' 5m; klcheck ;;
6-pre) has enable-venc-av1 && die "venc-av1 must be off for the pre-test"; bash "$ENCT" av1 || die "AV1 encode test failed: keep venc-av1 OFF"; klcheck ;;
6)  has enable-venc-av1 || die "flag venc-av1 must be on"; fresh_xpc; bash "$ENCT" system || die "encode system with AV1"; klcheck ;;
7)  [ "$u" = 92AAC3DA-EB75-3788-A05E-F4FC09B6CE63 ] || die "the integrated core is not running"
    ioreg -w0 -r -n IntelAccelerator -l | grep -E 'AppleJPEGNumCores|XeGfxVTOOP' || die "VT nub without AppleJPEGNumCores (nvram-jpeg on + reboot?)"
    has enable-vt-jpeg || die "flag jpeg must be on"; fresh_xpc
    "$VT2" | tee "$OUT/7-vtcheck2.txt"
    grep -q 'JPEG .*YES' "$OUT/7-vtcheck2.txt" || echo "NOTE: VTIsHardwareDecodeSupported(JPEG) not YES"
    grep -q 'JPEG  decode (HW-required): .*frames, decoder HW=YES' "$OUT/7-vtcheck2.txt" || die "JPEG HW-required (out-of-process) failed"
    ulog 'subsystem == "io.hackintosh.xejpeg" OR (subsystem == "com.hp.xegfx" AND category == "vtoop")' 5m; klcheck ;;
*) sed -n 2,17p "$0"; exit 2 ;;
esac
echo "step $S: PASS"
