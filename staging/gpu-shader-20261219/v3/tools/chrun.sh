#!/bin/bash
# chrun.sh OUT SECS URL [args]: run Playwright's Chromium directly (fresh profile, GPU sandbox off so driver env/logs
# work), window 1920x1024 @2x, stderr+stdout -> OUT; killed after SECS. Env (XEMTL_*, INTEL_DEBUG, ANV_*) passes through.
OUT=$1; SECS=$2; URL=$3; shift 3
C="${EXE:-$HOME/hackintosh/tools/pw-gpu/browsers/chromium-1260/chrome-mac-x64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing}"
P=$(mktemp -d /private/tmp/claude-501/chrprof.XXXX)
"$C" --user-data-dir=$P --no-first-run --no-default-browser-check --disable-gpu-sandbox --window-size=1920,1024 \
  --enable-logging=stderr --v=0 "$@" "$URL" > "$OUT" 2>&1 & PID=$!
sleep $SECS; kill $PID 2>/dev/null; sleep 2; kill -9 $PID 2>/dev/null; rm -rf $P
