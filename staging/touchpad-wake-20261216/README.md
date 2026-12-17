# Touchpad phantom scroll / Mission Control after wake: VoodooI2CHID contact release (2026-12-16)

Staged only. Nothing is installed. Only `EFI/OCXE` is targeted; `EFI/OC` stays the fallback.

## TL;DR
- **Root cause (proven from source; not yet reproduced live):** VoodooI2CHID never ends the touches that are
  still down when the device goes to sleep.
  - A finger or palm rests on the pad while the lid closes. The device is then put to HID SLEEP and sends no
    break-touch. So the HID transducer keeps `tip_switch = 1`, VoodooInput keeps `touch_active[]` set, and the
    macOS multitouch stack keeps that finger "down" at its old position.
  - On the first touch after wake, VoodooInput sends the reused identifier as an already **active** finger
    (`kTouchStateActive`, not `Start`). The finger jumps from the old position (usually the bottom/palm-rest
    edge) to the new one, so the stack sees an upward drag: phantom **scroll up**.
  - Stale and new fingers add up to 3 or 4 fingers moving up: **Mission Control**.
  - Linux handles this case: `input_dev_release_keys` on suspend/resume and hid-multitouch `mt_release_contacts`.
    VoodooI2CHID (2727793 and upstream master 6333241) and VoodooInput 1.1.7 have no equivalent.
- **Fix:** VoodooI2CHID 1.0.2 HP = the installed source (VoodooI2C 5c0c99c / VoodooI2CHID 2727793, which
  built 1ba930b0) plus `source/0001-hp-wake-contact-release.patch`.
  - On sleep, the event driver stops accepting reports, records which contacts are down, and resets their HID state.
  - On wake, it accepts reports again. The first report sends **one lift frame** for the recorded contacts
    before that report is parsed, so the new touch starts clean.
  - The fix covers the touchpad (PTP driver) and the touchscreen (touchscreen driver).
  - It is on by default. The boot-arg `-vi2chidnorelease` turns it off.
- **GPIO interrupt mode stays.** The bug does not depend on IRQ versus polling: the same code path runs in
  both modes. The fix is in the HID layer, so both TPD0 and TPL0 can stay in GPIO mode
  (re-enable with the existing step-2 script, below).

## Evidence chain
| item | status | evidence |
|---|---|---|
| Mission Control is triggered by trackpad gestures ("fluid gesture") | proven | Dock log `[com.apple.dock:missioncontrol] Changing from mode .none to .showAllWindows with fluid gesture` (many per boot, in both the polling and the IRQ boots) |
| The 21:55–21:59 Mission Control bursts were NOT gestures | proven | Those entries are `.none to .showAllWindows` without "fluid gesture", each right after `app-state-handler Launch notification` + `SendNotification`: Mission Control.app was launched (keyboard key or something else). Excluded from the evidence |
| IRQ path healthy after wake (no storm, no lost IRQs) | proven | 21:58, after the 21:48 lid wake: `HPGPIOIrqStats` total = handled = 19177, stray 0, max_since_enable 1, tripped 0; TPD0 `Interrupt Mode = GPIO`, gpioIRQ 8 (level-low); `RegisteredPinDiag cfg0=80900102` (level + RXINV, correct) |
| No wake-time re-arm bug in VoodooGPIO | proven (source) | `intel_pinctrl_suspend/resume` save and restore IE; the nub's IOInterruptEventSource stays explicitly disabled until VoodooI2CHIDDevice wakes (`explicitDisable`), and the level pin re-fires on unmask. Upstream #18/#23 (`717ab2a`, `7c086e2` "mask GPI_IE before clearing GPI_IS") are already covered: `intel_gpio_irq_mask_unmask` clears IS before it changes IE, and patch 0002 masks/clears everything at start |
| Core #595 "Set GPIO pin interrupt type before reporting it" missing from core 5c0c99c | not relevant on Intel | `VoodooGPIOIntel::getInterruptType` returns the GPI0 (IRQ 14, level) type, so the source auto-disables correctly (`enables` ≈ `total` in the stats) |
| Event driver is a PM child of VoodooI2CHIDDevice; VoodooInputSimulatorDevice is its child | proven (live) | `ioreg -p IOPower`: I2C0 > controller > VoodooI2CHIDDevice > VoodooI2CPrecisionTouchpadHIDEventDriver > VoodooInputSimulatorDevice (same for I2C1/touchscreen). So the event driver sleeps before the HID device stops IRQs and wakes after it restarts them |
| A contact down at sleep is never lifted | proven (source) | `VoodooI2CHIDDevice::setPowerState(0)` sends HID SLEEP then `stopInterrupt()`, and nothing reaches the event driver. `VoodooI2CMultitouchHIDEventDriver::setPowerState` is a no-op; the PTP one only re-enters PTP mode. VoodooInput `constructReportGated` clears `touch_active[]` only when a frame arrives with no active transducer; its `setPowerState` is a no-op |
| The first post-wake touch is sent as an active, jumping finger | proven (source) | VoodooInput: `finger_data.State = touch_active[touch_id] ? kTouchStateActive : kTouchStateStart`, with `touch_id = secondaryId % 15` reused by the PTP device |
| This is what the user saw | **strong inference, not reproduced** | Matches the symptom: always upward (old contact near the bottom edge), right after wake. This session could not reproduce it live: the machine had been rolled back to polling at 21:59, then a kernel panic (spindump) forced a reboot at 22:09. `tools/mtlog.py` captures the proof on the next wake (below) |
| The bug is not specific to IRQ mode | inference | The same code runs in both modes. Lid-close sleeps happened in the polling era too (16:15, 17:04), but most of today's lid sleep testing came together with the IRQ switch |

## Fix (source/0001-hp-wake-contact-release.patch, 3 files, VoodooI2CHID only)
- `VoodooI2CMultitouchHIDEventDriver::setPowerState` (touchscreen, stylus) and the PTP `setPowerState` call
  `hpPowerChange(on)`. It runs on the event driver's command gate.
  - **sleep:** set `hp_suspended`, record a bitmask of finger transducers with tip or button down, and set
    `tip_switch`/`physical_button`/`tip_pressure` to 0 with no coordinate change.
  - **wake:** clear `hp_suspended`.
- `handleInterruptReport` drops reports while `hp_suspended` is set. These are reports latched before or at
  sleep, read when the HID device restarts its IRQ before the event driver is awake.
  - On the first report after wake, `hpSendLift()` sends one frame with the recorded transducers (tip = 0, same
    position) straight to the multitouch interface, stamped 30 ms before the report.
  - VoodooInput then emits `kTouchStateStop` for each, plus its no-touch frames, and clears `touch_active[]`.
  - The real report is parsed after that, so a new touch starts as `kTouchStateStart` at its own position.
  - The lift is sent at that point, not at sleep time, because only then are VoodooInput and AppleMultitouch
    (PM children of the event driver) awake again.
- Visible state: `ioreg -rlw0 -c VoodooI2CMultitouchHIDEventDriver | grep HPWake`.
  - `HPWakeContactRelease = "on"`.
  - `HPWakeLiftedContacts = N`: the number of contacts released after wakes. It increases only when
    something was left down.
  - `sudo dmesg | grep "left down at sleep"`.
- Not changed: VoodooI2C core (Honor 9dc47153), VoodooGPIO, VoodooInput, VoodooI2CHIDDevice.

## Build (reproducible)
- `source/build-vi2chid.sh` builds with Apple clang 21.0.0 (clang-2100.1.1.101), MacKernelSDK 3f75008 and
  `-ffile-prefix-map`/`-no_uuid`/`strip -x`. It is the same pipeline as `usb/kext-update-20261216`, pointed at
  the installed sources in `~/hackintosh/src/touchpad-wake-20261216/VoodooI2C.orig`:
  - VoodooI2C 5c0c99c, from `git archive`.
  - Satellite VoodooI2CHID 2727793, the submodule pin of 5c0c99c.
  - VoodooGPIO 733dc80 headers.
- `PATCH=$PWD/source/0001-hp-wake-contact-release.patch VERSION=1.0.2 OUT=<dir> bash source/build-vi2chid.sh`
  produces binary sha256 `320f8cf8…` unsigned (two builds identical). After `codesign -s - -f` it is
  `df7d3091…`, the staged kext (ad-hoc signing is deterministic: checked twice).
- Base check: the unpatched build defines the same 322 symbols as the installed 1ba930b0, and has the same
  Info.plist `IOKitPersonalities` and `OSBundleLibraries`.
  - Import differences come only from the SDK: MacKernelSDK has reserved IOHIDEventService vtable slots,
    while the Xcode 13.1 SDK has named methods in the same slots. There is also no stack protector.
    The `usb/kext-update-20261216` VoodooI2CHID-idle build accepted the same differences.
- Patch adds 2 functions, and 1 import, `_PE_parse_boot_argn`. That import resolves with the same KPI set:
  VoodooGPIO 1.1.1 imports it with the same libraries, and it parsed `-vgpioguard` on this machine
  (`HPGPIOStormGuard = armed`).
- No new compiler warnings in the changed code (checked with `-w` removed).

## Install (you; OCXE only, one change per boot)
OCXE is currently back in polling (`apply_touchpad_irq_v2.py --off` at 21:59).
1. **Fix (boot 1):**
   ```
   python3 -I ~/hackintosh/usb/touchpad-wake-20261216/install_touchpad_wake.py /Volumes/OCBOOT --variant OCXE
   ```
   - It swaps only `EFI/OCXE/Kexts/VoodooI2CHID.kext` 1ba930b0 → df7d3091, and refuses any other installed hash.
   - It backs up `config.plist` and the kext to `~/hackintosh/backups/` and runs ocvalidate. `config.plist`
     itself is not edited.
   - Tested on a scratch copy of EFI/OCXE: "No issues found", it is idempotent, and `--off` restores a
     byte-identical kext.
   - Boot "OpenCore XeGfx (HP)".
2. **GPIO interrupt mode back on (boot 2, or the same boot if you accept two changes):**
   ```
   python3 -I ~/hackintosh/usb/touchpad-idle-20261215/touchpad/apply_touchpad_irq_v2.py /Volumes/OCBOOT --variant OCXE --step 2 --guard
   ```
   This brings back the 21:02 state: both TPD0 and TPL0 in GPIO mode, `-vgpioguard`, VoodooGPIO 4adf87a3.
   Tested on a scratch copy from the current polling state: ocvalidate "No issues found", boot-args 690 B.
3. After several good days: same commands with `--variant OC`.

## Verify
- `ioreg -rlw0 -c VoodooI2CMultitouchHIDEventDriver | grep HPWake` must show
  `HPWakeContactRelease = "on"` on both drivers.
- `ioreg -rlw0 -c VoodooI2CDeviceNub | grep '"Interrupt Mode"'` must show `GPIO` twice (after step 2).
- Repro test:
  1. Start the logger: `python3 -I ~/hackintosh/usb/touchpad-wake-20261216/tools/mtlog.py 0 ~/Desktop/mtlog.txt`.
     It needs no sudo. Touch the pad once, so you know which `devN` it is.
  2. Rest two or three fingers or a palm on the lower part of the pad **while closing the lid**.
  3. Wait 30 s, open the lid, and touch the pad in its upper half.
  4. Before the fix, the first frame after the time gap shows ids in state 4 (touching) that jump in y.
     After the fix, new ids start with state 1/3.
  5. Check that `HPWakeLiftedContacts` went up, and that no scroll and no Mission Control happen.
- Dock check: `/usr/bin/log show --last 10m --predicate 'process == "Dock" AND eventMessage CONTAINS "fluid gesture"' --style compact`
  should show no entry at the wake time.

## Rollback
- Immediate: boot the default "OpenCore (HP macOS)" entry (EFI/OC, untouched).
- Undo the fix: `python3 -I ~/hackintosh/usb/touchpad-wake-20261216/install_touchpad_wake.py /Volumes/OCBOOT --variant OCXE --off`.
  You can also copy back `installed-backup/VoodooI2CHID.kext-1ba930b0`.
- Turn the fix off without swapping the kext: add `-vi2chidnorelease` to boot-args. Insert it early, not at
  the end, because of the 1023-byte limit.
- If you need the touchpad usable before installing: OCXE is already in polling now. Polling is **not** a fix,
  because the same stale-contact path exists there too.

## Not done / open
- Not reproduced live (see the evidence table). `mtlog.py` gives the proof on the first wake with the old or
  the new kext.
- No "sticky finger" timeout (Linux `MT_QUIRK_STICKY_FINGERS`, which ends a contact if no report comes for
  100 ms while awake). It is only needed if phantoms also appear without sleep. If they do, that is the next
  change.

## Files
- `kexts/VoodooI2CHID.kext`: the fix, 1.0.2, df7d3091.
- `installed-backup/VoodooI2CHID.kext-1ba930b0`: the installed kext, used for `--off`.
- `install_touchpad_wake.py`: install, `--off`, `--dry-run`.
- `source/0001-hp-wake-contact-release.patch`, `source/build-vi2chid.sh`.
- `tools/mtlog.py`: per-device MultitouchSupport frame logger, no sudo.
- `SHA256SUMS`.
- Source trees: `~/hackintosh/src/touchpad-wake-20261216/{VoodooI2C.orig,VoodooI2C}`.
- VoodooInput 1.1.7 source (d897813), for reading: `~/hackintosh/downloads/voodooinput-20261216`.
