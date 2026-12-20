#!/bin/bash
# c159.sh OUT URL SECS [extra chrome args]: the user's Chrome 159 started directly (temp profile, GPU sandbox off so
# env reaches the driver) with the user's flags --enable-zero-copy --enable-gpu-rasterization --ignore-gpu-blocklist,
# window 1920x1024 @2x; mm3.mjs attaches over CDP (Playwright's own launch of Chrome 159 breaks its network service:
# net::ERR_INVALID_HANDLE) and logs rAF frames/s. Chrome stderr (ANV diag lines) + frame stats -> OUT.
# Env passes through (XEMTL_ICD_LIB, ANV_*, INTEL_MEASURE). EXE= another browser binary; NOSBX=0 keeps the GPU sandbox.
OUT=$1; URL=$2; S=$3; shift 3
EXE="${EXE:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"; PORT=${CDP_PORT:-9333}
P=$(mktemp -d /private/tmp/claude-501/c159prof.XXXX)
SB=--disable-gpu-sandbox; [ "${NOSBX:-1}" = 0 ] && SB=
"$EXE" --user-data-dir=$P --no-first-run --no-default-browser-check --remote-debugging-port=$PORT $SB \
  --window-size=${WIN:-1920,1024} --enable-logging=stderr --disable-backgrounding-occluded-windows --disable-renderer-backgrounding --disable-background-timer-throttling --enable-zero-copy --enable-gpu-rasterization \
  --ignore-gpu-blocklist "$@" "$URL" > "$OUT.chrome" 2>&1 & PID=$!
for i in $(seq 40); do curl -s -m 1 127.0.0.1:$PORT/json/version >/dev/null && break; sleep 0.25; done
export PATH=~/tools/node-v26.15.0-darwin-x64/bin:$PATH
CDP_PORT=$PORT node /Users/bangmaple/hackintosh/usb/gpu-shader-20261219/v3/tools/cdpmm.mjs $S > "$OUT" 2>&1
kill $PID 2>/dev/null; sleep 2; kill -9 $PID 2>/dev/null; cat "$OUT.chrome" >> "$OUT"; rm -f "$OUT.chrome"; rm -rf $P
