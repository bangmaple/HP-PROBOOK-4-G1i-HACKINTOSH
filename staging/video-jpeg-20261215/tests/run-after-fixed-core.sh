#!/bin/sh
# SPDX-License-Identifier: MIT
# run-after-fixed-core.sh: the staged live tests of video-jpeg-20261215, in order of risk. Run as your user (no sudo),
# ONLY after (1) the idr-fixed XeGfx core is installed (the 04:51 panic: drm_syncobj_destroy idr_remove) and (2) the
# fixed libintelxeav1dec (video-system fix 1, 374d286a, not the deadlocking 3bf5c726) is installed, so that
# VTDecoderXPCService does not hang. Nothing here installs anything; it stops at the first failure.
# None of these programs creates or destroys a DRM syncobj (EXECBUFFER2 + GEM_WAIT only).
#   sh tests/run-after-fixed-core.sh [stage]     stages: pre jpeg-raw jpeg-vt mpeg2-ref mpeg2-raw mpeg2-vt (default: all)
set -u
cd "$(dirname "$0")/.." || exit 1
B=./build T=./testdata
step() { echo; echo "=== $*"; }
klog() { /usr/bin/log show --last "${1:-2m}" --predicate 'process == "kernel" AND (eventMessage CONTAINS[c] "xegfx" OR eventMessage CONTAINS[c] "i915" OR eventMessage CONTAINS[c] "GPU HANG" OR eventMessage CONTAINS[c] "reset")' --style compact 2>/dev/null | tail -n 15; }
gtcheck() { echo "-- kernel log (last 2 min):"; klog 2m; }
die() { echo "STOP: $*"; gtcheck; exit 1; }
want() { [ -z "${ONLY:-}" ] || [ "$ONLY" = "$1" ]; }
ONLY=${1:-}

if want pre; then
	step "pre: installed userland and VT health (no GPU work by us)"
	shasum -a 256 /Library/GPUBundles/xemtl/libintelxeav1dec.dylib | grep -q '^3bf5c726' && die "deadlocking libintelxeav1dec 3bf5c726 still installed (video-system FIX-20261215-vtoop-deadlock.txt)"
	$B/vtjpegtest hook || die "registry takeover self-test"
	$B/vtjpegtest gate $T/imageio-1080p.jpg $T/cam1080-422-nodht.jpg || die "gate (Apple software JPEG through VT)"
	$B/vtjpegtest gate2 $T/imageio-1080p.jpg $T/cam1080-422-nodht.jpg || die "gate2 (refused factory -> Apple decoder)"
fi
if want jpeg-raw; then
	step "jpeg-raw: MFX JPEG decode, raw (re-validation of the 2026-12-15 pre-panic results)"
	$B/vcsprobe || die "VCS store test"
	for f in t640x480-420 imageio-64x48 imageio-1080p cam1080-422-nodht cam1080-422-rst cam1440x1920-422 odd1001x751-420 odd33x17-422 q50-1280x720-420; do
		$B/xejtest $T/$f.jpg 20 || die "xejtest $f"
	done
	gtcheck
fi
if want jpeg-vt; then
	step "jpeg-vt: libxejpegdec.dylib JPEG decoder through VideoToolbox (in-process registration, RequireHW)"
	$B/vtjpegtest ref $T/imageio-1080p.jpg $T/cam1080-422-nodht.jpg $T/odd1001x751-420.jpg || die "Apple reference"
	$B/vtjpegtest hw $T/imageio-1080p.jpg $T/cam1080-422-nodht.jpg $T/odd1001x751-420.jpg || die "hw"
	for f in imageio-1080p cam1080-422-nodht odd1001x751-420; do
		python3 -I - "$T/$f.jpg" <<'PY' || die "pixel compare $f"
import sys, math
f = sys.argv[1]; a = open(f + '.hw.nv12', 'rb').read(); b = open(f + '.sw.nv12', 'rb').read()
n = min(len(a), len(b)); se = sum((a[i] - b[i]) ** 2 for i in range(0, n, 7)); m = max(abs(a[i] - b[i]) for i in range(0, n, 7))
p = 99 if se == 0 else 10 * math.log10(255 * 255 * len(range(0, n, 7)) / se)
print('  %s: hw vs Apple PSNR %.2f dB, max diff %d' % (f, p, m)); sys.exit(0 if p > 35 else 1)
PY
	done
	gtcheck
fi
if want mpeg2-ref; then
	step "mpeg2-ref: Apple's software MPEG-2 decoder on the m2enc streams (validates streams + expected pictures; no GPU work by us)"
	$B/vtjpegtest m2ref $T/m2-prog-64x64.m2v $T/m2-prog-720x576.m2v $T/m2-field-64x64.m2v $T/m2-field-1920x1088.m2v || die "m2ref: the test streams or their expectations are wrong - fix m2enc before any GPU MPEG-2 test"
fi
if want mpeg2-raw; then
	step "mpeg2-raw: FIRST EVER MFX MPEG-2 submissions (new command stream). Smallest first; a GPU hang/reset here means stop."
	for f in m2-prog-64x64 m2-field-64x64 m2-prog-720x576 m2-field-1920x1088; do
		$B/m2test $T/$f.m2v || die "m2test $f"
		gtcheck
	done
fi
if want mpeg2-vt; then
	step "mpeg2-vt: libxejpegdec.dylib MPEG-2 decoder through VideoToolbox (in-process registration, RequireHW)"
	$B/vtjpegtest m2hw $T/m2-prog-720x576.m2v $T/m2-field-1920x1088.m2v || die "m2hw"
	$B/vtjpegtest m2ref $T/m1-prog-352x288.m2v || die "m2ref MPEG-1 (Apple decodes the hand-over stream)"
	$B/vtjpegtest m2handover $T/m1-prog-352x288.m2v || die "m2handover (uncovered stream -> Apple's decoder object)"
	gtcheck
fi
echo; echo "ALL REQUESTED STAGES PASSED"
