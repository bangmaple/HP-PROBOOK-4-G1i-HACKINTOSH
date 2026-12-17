#!/bin/zsh
# Read-only check after booting with xegfx-disp-ext set and a display connected at boot.
L=/usr/bin/log
echo "== NVRAM gate"; nvram 7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-ext 2>&1 | awk '{$1="";print}'
echo "== core sha (expect 743c6aac or later with X1)"; shasum -a256 /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx | cut -c1-8
echo "== ioreg XeGfxExtLevel"; ioreg -l -w0 | grep -o '"XeGfxExtLevel" = [0-9]*' | head -2
echo "== X1 log lines"; $L show --last boot --style compact --predicate 'eventMessage CONTAINS "X1" AND eventMessage CONTAINS "XeGfx"' 2>/dev/null | grep -v "log run" | cut -c1-220 | head -30
echo "== kms mirror lines"; $L show --last boot --style compact --predicate 'eventMessage CONTAINS "X1 mirror"' 2>/dev/null | grep -v "log run" | cut -c1-200 | head -20
echo "== displays"; system_profiler SPDisplaysDataType 2>/dev/null | grep -E "^\s+[A-Za-z].*:$|Resolution|Mirror|Online|Connection"
echo "== GPU sanity"; sysctl -n debug.xegfx_stage 2>/dev/null; sysctl debug.xegfx_gt 2>/dev/null | head -3
