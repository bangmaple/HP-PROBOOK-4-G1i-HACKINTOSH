#!/bin/bash
# Stage usb/arc-xegfx/vi2c/VoodooI2C.kext = Honor's bundle (Info.plists, VoodooI2CServices, VoodooInput)
#   + core from VoodooI2C master 1b660b6 + Arrow Lake LPSS D3 context save/restore (port of ThinkBook lpss-pm)
#   + VoodooGPIO 733dc80 + ThinkBook gpio-intc105e (GPI_IS offset, 3-bit PAD_OWN) for interrupt mode.
set -euo pipefail
HONOR=${HONOR:-/Volumes/OCBOOT/EFI/OC/Kexts/VoodooI2C.kext}
OUT=~/hackintosh/usb/arc-xegfx/vi2c/VoodooI2C.kext
rm -rf "$OUT"; mkdir -p "$(dirname "$OUT")"; ditto --noextattr "$HONOR" "$OUT"
cp ~/hackintosh/src/vi2c/core-build/VoodooI2C "$OUT/Contents/MacOS/VoodooI2C"
G=~/hackintosh/src/vi2c/gpio-work/VoodooGPIO.kext.new
cp "$G/Contents/MacOS/VoodooGPIO" "$OUT/Contents/PlugIns/VoodooGPIO.kext/Contents/MacOS/VoodooGPIO"
cp "$G/Contents/Info.plist" "$OUT/Contents/PlugIns/VoodooGPIO.kext/Contents/Info.plist"
rm -rf "$OUT/Contents/_CodeSignature" "$OUT"/Contents/PlugIns/*/Contents/_CodeSignature
echo "staged $OUT"
