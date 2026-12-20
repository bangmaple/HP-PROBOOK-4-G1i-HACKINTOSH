# bluetoothd EXC_GUARD crashes: root cause (2026-12-20)

Verdict: stock bluetoothd (25G342) deliberately self-faults when HCI/transport init fails after the Intel controller
is left in a bad state by an unclean shutdown/panic (or IBF 2.5.4 on 12-13). Not caused by BTLEAdvFixup. No d7 built.

## Evidence
- 33 reports (/Library/Logs/DiagnosticReports/ExcUserFault_bluetoothd-*.ips) are identical: EXC_GUARD GUARD_TYPE_USER
  codes 0x6000000000000012,0x2 ("Application Triggered Fault"); fault thread top frames os_fault_with_payload <-
  bluetoothd+0x1595f6 (32x) or +0x159793 (1x), caller +0x0e8360 (main init), then libdispatch.
- Disassembly (otool -tV, uuid 17104431-fb09-31f1-9dff-a4ee18356314): +0x1595f6 follows os_log "Transport layer
  initialization failed" (category CBCrash) and calls _os_fault_with_payload(0x12,2); +0x159793 follows
  "HCI initialization failed". Init function 0x1001590af runs before any HCI traffic our patches touch; bytes are stock
  (scan_btd windows addr/clock/phy/len are in unrelated functions).
- Each crash ~16-17 s after launch (launchd respawn loop), loops stop when the controller recovers.
- Timeline vs system events:
  - 12-13 11:35-11:39 x16, 12-14 02:40-02:45 x5: IntelBluetoothFirmware 2.5.4 (bm3_usb "Can't obtain vendorID and
    productID"); fixed by revert to 2.5.3 (HP-NOTES). BTLEAdvFixup not installed yet (first 0.9.13 on 12-17).
  - 12-14 03:52/03:55/03:57: XeGfx boot failures, shutdown stalls 03:47-04:12.
  - 12-15 18:24/18:27: right after Kernel panics 18:22:16 and 18:23:53 (no BTLEAdvFixup).
  - 12-18 05:21: hibernation test, first power-on was a fresh boot after S4 (unclean).
  - 12-19 21:50,21:53,21:58x2,22:06,22:10: right after Kernel panics 21:46:31, 22:02:32, 22:04:53 (core16 GPU kernel
    tests) plus shutdown stalls 21:59 and 22:10.
- Zero crashes in the current era: d6 installed 12-20 05:xx; ~12 clean reboots since (last 15:29), none crashed.
- Pre-0.9.13 crashes (23 of 33) prove the crash class exists without our plugin.

## Mechanism (inference, not reproduced)
Panic/hard reset leaves the USB controller (8087:0033) powered in a state where IBF's firmware download/ID read fails;
bluetoothd HCI init fails and stock code faults on purpose; it recovers after a few respawns or a cold power cycle.

## Limits
Persisted unified log for 12-13..12-19 is gone (Persist starts 12-20 01:36), so the exact bm3_usb lines at the 12-19
crashes are not verified. Not testable now without a reboot/panic (forbidden).

## User steps
- If it recurs after a panic: wait ~1 min (loop self-ends) or power off fully (hold off 10 s, unplug AC) instead of warm reboot.
- Keep IBF 2.5.3. A real fix would live in IBF (reset/re-init controller on probe failure), not in BTLEAdvFixup.
