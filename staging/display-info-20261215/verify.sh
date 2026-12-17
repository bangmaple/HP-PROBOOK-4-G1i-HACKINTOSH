#!/bin/bash
# No sudo. Prints what macOS now believes about the internal panel.
HERE="$(cd "$(dirname "$0")" && pwd)"
T=$(mktemp -d)
echo "== kext / gate"
kextstat 2>/dev/null | grep -o 'org.watchthelight.XeGfxDisplay ([^)]*)'
nvram xegfx-disp-panelinfo 2>/dev/null || echo "xegfx-disp-panelinfo: not set"
ioreg -r -c XeGfxIntelKMSFramebuffer -d 1 | grep -E '"XeGfxPanelInfo"|"XeGfxDisplayVersion"'
echo "== override"
plutil -p /Library/Displays/Contents/Resources/Overrides/DisplayVendorID-dae/DisplayProductID-148d | grep -E 'ProductName|ppmm' || true
echo "== driver modes 1/3 and default candidates (userland table)"
ioreg -r -a -c XeGfxIntelKMSFramebuffer -d 1 > "$T/fb.plist"
python3 -I "$HERE/tools/decode-iofbconfig.py" "$T/fb.plist" | grep -E 'dims|^0x0000000[13] |1600x1200 60'
echo "== model of the default pick on this table"
python3 -I "$HERE/tools/sim-default-mode.py" "$T/fb.plist" | head -2
echo "== CoreGraphics (current mode, size, default-flagged mode)"
if [ ! -x "$T/modes" ]; then xcrun swiftc -O -o "$T/modes" "$HERE/tools/modes.swift" 2>/dev/null; fi
"$T/modes" | grep -E 'screenSize|CURRENT|ioflags 0x[0-9a-f]*[4567cdef] *$|1920x1200' | sort -u | head -12
system_profiler SPDisplaysDataType 2>/dev/null | grep -E 'Resolution|Looks like|Display Type'
rm -rf "$T"
