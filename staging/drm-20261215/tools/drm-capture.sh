#!/bin/zsh
# Read-only DRM test capture. No sudo, writes only into ~/hackintosh/usb/drm-20261215/hw-test-<time>-<label>/.
#   zsh drm-capture.sh <label>      e.g. music-lossless, tv-trailer, tv-plus-episode, safari-netflix
# 1. starts a clock, 2. you run ONE test, 3. press Enter, 4. it saves the unified log of that window.
set -u
LABEL="${1:-test}"
OUT=~/hackintosh/usb/drm-20261215/hw-test-$(date +%Y%m%d-%H%M%S)-$LABEL
mkdir -p "$OUT"
START=$(date "+%Y-%m-%d %H:%M:%S")
echo "start $START" > "$OUT/window.txt"
{
  sw_vers; echo
  sysctl -n debug.hpunfair.status 2>/dev/null || echo "debug.hpunfair.status: not present (HPUnfair not loaded)"
  kextstat 2>/dev/null | grep -i -E "lilu|whatever|HPUnfair|xegfx" | awk '{print $6,$7}'
  nvram boot-args 2>/dev/null | tr ' \t' '\n\n' | grep -E "hpunfair|unfairgva|shikigva" || echo "no hpunfair/unfairgva/shikigva boot-arg"
  ioreg -l -w0 2>/dev/null | grep -o -E '"(IOGVA[A-Za-z]*|IOVARendererID|hwgva-id)" = [^,}]{0,80}' | sort -u
} > "$OUT/state-before.txt" 2>&1
echo "Capture running since $START. Do ONE test now (note the exact error text/code on screen), then press Enter."
read -r _
END=$(date "+%Y-%m-%d %H:%M:%S")
echo "end $END" >> "$OUT/window.txt"
sysctl -n debug.hpunfair.status > "$OUT/hpunfair-after.txt" 2>/dev/null || true
echo "Saving log $START .. $END (takes a minute)"
/usr/bin/log show --start "$START" --end "$END" --style compact --info --predicate '
  process IN {"fpsd","fairplayd","lskdd","adid","mediaplaybackd","mediaserverd","VTDecoderXPCService","TV","Music","AMPLibraryAgent","AMPDevicesAgent","com.apple.WebKit.GPU","itunescloudd","fairplaydeviceidentityd"}
  OR eventMessage CONTAINS[c] "fairplay" OR eventMessage CONTAINS[c] "hdcp" OR eventMessage CONTAINS "GVA "
  OR eventMessage CONTAINS[c] "lskd" OR eventMessage CONTAINS[c] "contentkey" OR eventMessage CONTAINS[c] "protected"
  OR eventMessage CONTAINS "hpunfair" OR eventMessage CONTAINS[c] "lossless" OR eventMessage CONTAINS "CDMFairPlay"' \
  > "$OUT/drm-log.txt" 2>&1
/usr/bin/log show --start "$START" --end "$END" --style compact --predicate 'messageType == error OR messageType == fault' \
  | grep -i -E "fpsd|fairplay|lskd|hdcp|GVA|VideoToolbox|WebKit.GPU|mediaplayback|Music|TV\[|adid|protected|FigCPE|CoreFP" \
  > "$OUT/drm-errors.txt" 2>&1
echo "lines: $(wc -l < "$OUT/drm-log.txt") log, $(wc -l < "$OUT/drm-errors.txt") errors -> $OUT"
echo "Top error sources:"; awk '{print $4}' "$OUT/drm-errors.txt" | cut -d'[' -f1 | sort | uniq -c | sort -rn | head -8
