# hid-warn-20261220: "Invalid digitizer transducer" and iohid ff0c warnings

Result: **both are harmless Apple-side noise. No fix, no kext built, nothing to install (no install.sh/rollback.sh).**
A "fix" would mean adding fake Digitizer/Finger collections to keyboards and mice, or hiding the log: a guard, not a root cause.

## 1. "Invalid digitizer transducer" (kernel, com.apple.iohid, level E)
Boot 15:29:36 today: 5 lines, 15:29:38.9 to 15:29:42.4, none after (evidence/log-current-boot.txt). Same pair at the 15:04 boot.
Emitters (registry id -> device):
- AppleMultitouchTrackpadHIDEventDriver 0x1000004a2 / 0x1000004b9 -> VoodooInputSimulatorDevice "Magic Trackpad 2" (touchpad / touchscreen engines)
- IOHIDEventDriver 0x100000622 / 0x10000062a -> TrackpointDevice "Mouse" (VoodooI2C, pointer only)
- AppleHIDKeyboardEventDriver 0x100000664 -> **USB "F108Pro Dongle" keyboard interface** (no Voodoo code involved)

Root cause: macOS 26.x IOHIDFamily. IOHIDEventDriver::parseElements() calls setDigitizerProperties() for every event driver.
Open source (IOHIDFamily-870.60.4) has `require(_digitizer.transducers, exit);` there, silent. In the 26.7.3 kernel it logs
"%s:0x%llx Invalid digitizer transducer" (function 0xffffff80026608da, `ivars+0x60 == NULL` -> log, xref 0xffffff8002660b7b;
the "... transducer count" twin is the `count == 0` case). `_digitizer.transducers` is only allocated when the device has a
Digitizer-page element with an X axis. So the message fires for any event-driver client with no Digitizer transducer:
keyboards, mice, and the Magic Trackpad 2 spoof. Descriptors (evidence/descriptors-decoded.txt):
- VoodooInput spoof: Digitizer/TouchPad collection holds only vendor ff00 usage 0x0c blobs (reports 0x3f/0x44), no Finger. This matches
  the real Magic Trackpad 2 layout; multitouch comes through AppleMultitouchDevice, not the Digitizer property.
- Predictive proof: the dongle's consumer interface (id 0x100000653) carries a Digitizer Puck(0x21) with X/Y in its parent
  descriptor, so transducers is non-NULL and **that** AppleHIDKeyboardEventDriver does NOT log. The keyboard-only interface does.
- The SYNA3135 / ELAN2513 raw VoodooI2CHIDDevice descriptors are valid PTP/touchscreen (Finger collections with X/Y) and are not the emitters.
- VoodooPS2 keyboard (IOHIDKeyboardEventDevice) logs nothing.

User-visible effect: none found. AppleMultitouchDevice + AppleMultitouchDeviceUserClient exist for both touchpad and touchscreen
engines; HP-NOTES records gestures/scroll working. Message appears once per boot per device.

## 2. iohid vendor page ff0c ("Matching has vendor DeviceUsagePage : ff0c ... transport and vendorID is missing")
Not a device-descriptor issue. Apple's own dext personality `AppleUserHIDEventDriver` in
/System/Library/DriverExtensions/com.apple.AppleUserHIDDrivers.dext/Info.plist lists `{DeviceUsagePage 0xff0c, DeviceUsage 3}`
in DeviceUsagePairs but has neither `Transport` nor `VendorID`. IOHIDFamily (xref 0xffffff80026568f4) warns for every
vendor-defined-page pair without them whenever that personality is evaluated against a device. This boot: 14 lines, 15:29:41.887 to 15:29:42.405 (6 at once, then 6 on re-match, 2 for the dongle interfaces), for VoodooI2CHIDDevice x2, VoodooInputSimulatorDevice x2, IOHIDPointingEventDevice x2 and the dongle. None of those devices has an ff0c collection (AirPods BT-AACP do, usages 0x11/0x18, unrelated to the warning).
Only at device publish time, so a narrow log window later in a boot never shows it; query the boot window.

## Proven vs untested
Proven: emitters and registry ids from this boot's log; ioreg descriptors decoded; log strings and single code xrefs in the
installed KC; the Apple-source `require` counterpart; the ff0c personality plist; negative control (0x653 silent).
Untested: whether a real Magic Trackpad 2 logs the same on 26.7.3 (no device); a patched descriptor was deliberately not tried
(would alter AppleMultitouch parsing for no benefit). Disassembly of a closed binary is read-only inference, not Apple's source.

Files: hidparse.py (read-only descriptor printer), evidence/*. Run `python3 -I hidparse.py <hex>` to decode.
