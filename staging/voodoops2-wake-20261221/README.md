# VoodooPS2 2.3.8: ~530 ms ApplePS2Controller SetState 2 on every wake

Date: 2026-12-21. Source: acidanthera/VoodooPS2 master 7eab4a3 (MODULE_VERSION 2.3.8; upstream has no 2.3.8 tag; the installed
OC/OCXE kext is byte-identical to Dortania `VoodooPS2-2.3.8-7eab4a3-RELEASE`). Working tree:
`~/hackintosh/src/voodoops2-wake-20261221` branch `hp-wake-latency` (uncommitted; diff = `voodoops2-hp-wake-diag.patch`).

## What the machine has (proven, ioreg 2026-12-21)
- `ApplePS2Controller` (WakeDelay=10, MouseWakeFirst=No, Default profile: the HPQOEM "ProBook" WakeDelay=0 profile does not match this board).
- `ApplePS2KeyboardDevice` -> `ApplePS2Keyboard`: the internal keyboard is PS/2 and is used.
- 4 x `ApplePS2MouseDevice` nubs, **no driver on any of them**: the 8042 reports Active PS/2 Multiplexing (4 aux ports) and nothing answers on them.
- Touchpad is I2C: `TPD0` -> VoodooI2CHIDDevice -> VoodooI2CPrecisionTouchpadHIDEventDriver (touchscreen `TPL0` also I2C).
  VoodooPS2Mouse/Trackpad plugins load but attach to nothing.

## Symptom (proven, pmset -g log)
Every wake, dark and full: `ApplePS2Controller driver is slow(msg: SetState to 2)` 517-538 ms (today's samples:
530, 524, 538, 533, 517, 528, 533, 538, 523 ms). Nearly constant => fixed timeouts, not device work.

## Root cause (code-proven mechanism, per-phase cost NOT yet measured)
`setPowerStateGated(kPS2PowerStateNormal)` (VoodooPS2Controller.cpp) runs a full 8042 re-init on wake because
`_resetControllerFlag` defaults to `RESET_CONTROLLER_ON_BOOT | RESET_CONTROLLER_ON_WAKEUP` and `FULL_INIT_AFTER_WAKE=1`:

1. `IOSleep(WakeDelay=10)`.
2. `resetController()`: disable clocks, flush, GetCommandByte, **TestController (0xAA) followed by `readDataPort(kPS2KbdIdx)` and
   `readDataPort(kPS2AuxIdx)`** - 0xAA returns one byte (0x55), so the second read can only end by timeout; TestKeyboardPort, TestMousePort.
   All with `_suppressTimeout=true`, so no "Timed out" log line.
3. `setMuxMode(true)` (3 loopback reads).
4. `resetDevices()`: keyboard F5 + F5 to each of the 4 empty mux ports, each followed by a `readDataPort()`.
5. enable ports, keyboard `initKeyboard()` (F6 + ACK compare, `submitRequestAndBlock`), aux nubs, IRQs.

Every `readDataPort()` that gets no byte spins `20000 x IODelay(7 us)` = **140 ms nominal** (plus ~1 us per `inb(0x64)` on this PCH,
so ~150-170 ms real); the compare variant is 70 ms. 3-4 such timeouts = the observed ~530 ms. Candidates: the extra aux read after
TestController (certain), TestMousePort on an empty aux line, and the empty mux ports in resetDevices.
**Not proven:** which reads time out. VoodooPS2 2.3.8 logs nothing on this path (only non-suppressed timeouts IOLog, and none appear
in `log show --last boot`), so the split cannot be read from existing logs. That is why the staged builds carry instrumentation.

This machine sleeps via S0ix (s2idle); the EC keeps the 8042 powered, so the cold-boot style controller reset on wake is not needed
for the keyboard (ps2rst=0/1 is the upstream-documented way to skip it, bugtracker #2574 and Changelog "ps2rst=0 boot-arg").

## Upstream
No newer release or commit; master HEAD = 2.3.8. No fix for wake latency. Existing knob: boot-arg `ps2rst` (bit0 = reset on boot,
bit1 = reset on wake), so `ps2rst=1` skips the wake reset. Boot-args are at 1011/1023 chars here, so a boot-arg is not an option;
the change below adds the same switch as a plist/RMCF property.

## Change (one logical change + diagnostics), `voodoops2-hp-wake-diag.patch`
- New Controller config key `ResetControllerOnWake` (bool), read in `setPropertiesGated` (Platform Profile / ACPI RMCF "Controller"
  / runtime setProperties). false clears `RESET_CONTROLLER_ON_WAKEUP` = skips `resetController()` + `resetDevices()`+flush on wake.
  Absent = previous behaviour. A `ps2rst` boot-arg still overrides it.
- Diagnostics (no behaviour change): timestamps each wake phase and counts `readDataPort()` timeouts; result in ioreg property
  `HPWakeDiag` on ApplePS2Controller and one IOLog line per wake, and `HPBootDiag` for the boot init. Format:
  `total=.. delay=.. reset=.. setmux=.. devices=.. ports=.. kbd=.. aux=.. irq=.. reads=N timeouts=N mask=0x.. timeout_us=.. rst=3 mux=1 (us)`
  (mask bit n = n-th read of that wake timed out).

Built with Command Line Tools only (no Xcode; `/usr/bin/xcodebuild` is the CLT stub), `build_controller.sh` (MacKernelSDK copied from
`~/hackintosh/src/ForbiddenItlwm-6g/MacKernelSDK`, no own .git so commit unknown; `-Os -fapple-kext -mkernel`, LTO off;
usage `SDK=<sdk> ./build_controller.sh <voodoops2-src> <out-exe> <version>`). Only the Controller executable is rebuilt;
Keyboard/Mouse/Trackpad/VoodooInput plugins are the unmodified Dortania 2.3.8 binaries (plugins import only
`PS2Request::PS2Request()` and `ApplePS2MouseDevice::metaClass` from the controller; both still exported; ApplePS2Controller layout is
not used by plugins). Export table identical to 2.3.8 except the 2 new diag methods; `_kmod_info` external; reproducible (two builds,
same sha256). OSBundleCompatibleVersion stays 2.3.8 so the 2.3.8 plugins still resolve.

## Staged
| dir | CFBundleVersion | behaviour | executable sha256 |
|---|---|---|---|
| `A-diag/VoodooPS2Controller.kext` | 2.3.9d1 | same as 2.3.8 + HPWakeDiag/HPBootDiag | dffe04ec8dd3005b... |
| `B-norst/VoodooPS2Controller.kext` | 2.3.9d2 | A + `ResetControllerOnWake=false` in Default profile | 1d76cc8fef8b5a63... |

Full hashes: `SHA256SUMS`. `kmutil print-diagnostics -p`: only ownership (501:20) and "Bad code signature" (identical for the
installed stock 2.3.8 kext; normal for OC-injected kexts); Dependencies: OK.

## Install (main agent; one change per boot; OCXE first, then OC)
OC and OCXE carry identical VoodooPS2Controller.kext; config.plist Kernel->Add entries need no change (same bundle paths,
same executable names).
1. Back up `/Volumes/OCBOOT/EFI/OCXE/Kexts/VoodooPS2Controller.kext`, replace with `A-diag/VoodooPS2Controller.kext`. Reboot,
   sleep/wake a few times (lid or menu), then:
   `ioreg -rc ApplePS2Controller -w0 | grep -E 'HPWakeDiag|HPBootDiag'` and `pmset -g log | grep 'ApplePS2Controller driver is slow'`.
   Expect same ~530 ms; HPWakeDiag shows which phase (reset/devices/kbd) owns it and how many reads timed out.
2. Next boot: replace with `B-norst/VoodooPS2Controller.kext`. Expect SetState 2 drop to roughly WakeDelay + keyboard init
   (tens of ms, likely below the pmset "slow" threshold so the line disappears); HPWakeDiag `rst=1`, reset/devices ~0.
   Alternative to B without a kext change: keep A and add `ResetControllerOnWake`=false to the "Controller" node of the RMCF
   in the HP Fn-keys SSDT (Darwin-gated).
3. When OCXE is good for a day, copy the same kext to OC.

## Verify after B (the user's must-keep list)
- Typing works immediately after wake (full wake and lid open), including after a dark wake.
- Fn keys: brightness, volume, mic mute F20 (hpfnkeysd), keyboard backlight.
- Wake by keypress from sleep (DeepIdleInputWake) still works.
- Touchpad (I2C, unaffected by this kext) gestures after wake.
- Caps Lock LED and key repeat after wake.
If the keyboard is dead or keys are stuck after a wake, roll back.

## Rollback
Restore the backed-up stock 2.3.8 `VoodooPS2Controller.kext` (= Dortania 7eab4a3 RELEASE,
`~/hackintosh/downloads/dortania-20261216/VoodooPS2-2.3.8-7eab4a3-RELEASE/VoodooPS2Controller.kext`, executable sha256 be6f3aa9dc889544...).
From OpenCore picker: boot OC (untouched) instead of OCXE.

## Risks
- Skipping the 8042 reset on wake: if firmware ever leaves the controller in a bad state (true S3 instead of S0ix, or EC reset),
  keyboard may need the reset; WakeDelay+keyboard F6 init still run. Variant A has zero behaviour change.
- Build is a CLT clang build, not the upstream Xcode build (different optimiser flags: -Os, no LTO); diagnostic code adds ~40 lines
  in the wake path (no allocations, one snprintf/IOLog/setProperty per wake on the PS2 workloop).
- Proven vs speculative: symptom, device set, code path and timeout constants are proven; the exact per-read attribution and the
  post-B number are speculative until A's HPWakeDiag is read.

## Not recommended
- Removing VoodooPS2Mouse/Trackpad plugins: they attach to nothing (no gain); wake cost is in the controller, not the plugins.
- `ps2kbdonly=1`: only skips the aux read in resetController/resetDevices for non-mux; boot-args are near the 1023 limit.
- WakeDelay=0: saves only 10 ms.
