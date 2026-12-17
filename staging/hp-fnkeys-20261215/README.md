# hp-fnkeys-20261215 v2: HP MIC MUTE key (the F9 key) on macOS

HP ProBook 4 G1i 14, BIOS DSDT `HPQOEM 8DEA`, VoodooPS2 2.3.8 (keyboard plug-in `a1e49032…`),
macOS 26.7.3 (25G342), OpenCore 1.0.8.
Staged only. Nothing has been installed into OCBOOT, `/Library` or any LaunchAgents folder.

**v2 changes:**
- This laptop has **no airplane key**, so the agent's airplane handling is now off. It comes back only
  with `--airplane`; the v1 Intel-HID finding is kept below for reference.
- The capture script now tests itself and reads the kernel message buffer.
- The production SSDT covers both HP mic-mute codes.
- A probe SSDT is staged as plan B.

## What the user saw (capture v1, 12-15 10:44)
- **Mic key alone (action-key layer):** nothing in any log, and no ACPI Notify on any of the 156 ACPI
  devices.
- **Fn + mic key:** Terminal echoed `^[[20~`, which is plain **F9**, so the mic icon sits on F9.
- **Why v1 logged nothing:** `LogScanCodes` was on ("set 1: kr=0x0, now 1"), yet no `sending key` line
  appeared anywhere, not even for Return.
  - The installed release binary does log: `otool` shows `IOLog("%s: sending key %x=%x %s")` taken
    when `LogScanCodes == 1` and the key goes down.
  - But the unified log on this machine gets about **10,000 corecapture/IO80211 lines per minute** (from
    `-itllog`), and the IOLog lines of other kexts are missing from it as well: HPECWake's start
    message and all VoodooPS2 lines are absent from this boot.
  - So reading `log stream` for kext IOLog lines doesn't work here. capture v2 also reads the
    kernel message buffer (`sudo dmesg`, `msgbuf=32 MB`).

## Root cause (mic mute)
- HP business keyboards send the mic-mute action as a PS/2 extended code.
  - systemd `60-keyboard.hwdb` has `KEYBOARD_KEY_81=micmute  # Fn+F8; Microphone mute button` for
    `pnHP*ProBook*`, EliteBook and ZBook, which is `e0 01`. Newer HP models use `KEYBOARD_KEY_82`, which
    is `e0 02` ("Mic mute, handled by hp-wmi").
  - atkbd numbering: `e0 xx` → `0x80|xx`.
- The PS/2 keyboard (`PS2K`, HPQ8002) is the only keyboard here. The I2C HID devices are the
  touchpad and the touchscreen; USB has the camera, fingerprint reader and BT.
- VoodooPS2 2.3.8 maps both `e0 01` and `e0 02` to `DEADKEY`, so the key is dropped silently.
- This machine's profile `HPQOEM/8DEA` matches no VoodooPS2 HP profile.
- macOS has no mic-mute key code, so something in user space must do the muting.
- Still to confirm with capture v2: which of the two codes this keyboard sends.

## What is staged

| File | What | sha256 |
|---|---|---|
| `SSDT-HPFNKEYS.aml` | Production. VoodooPS2 `RMCF` on `\_SB.PC00.LPCB.PS2K`: Keyboard → Custom ADB Map `e001=5a`, `e002=5a` (both → F20). Both codes are DEADKEY today. Returns 0 off macOS | `59a197012243a5f1…` |
| `SSDT-HPFNKEYS-PROBE.aml` | Plan B, one boot only: `e001`→F20(90), `e002`→F19(80), `e008`→F18(79), `e00b`→F17(64), `e00c`→F16(106), `e078`→F13(105) (macOS key code in brackets). All six are DEADKEY in the stock map | `c76c7c77ca33155b…` |
| `bin/hpfnkeysd` 1.1 | LaunchAgent: F20 → mute toggle on the default input. `--keywatch` prints every key code macOS sees. Airplane only with `--airplane` | `095e3e8976aad502…` |
| `bin/acpinotify-watch` | Prints every ACPI Notify macOS delivers (no root) | `b5bc2d55f0afe1f1…` |
| `bin/ps2logscan` | Sets VoodooPS2 `LogScanCodes` 0/1/2 at runtime | `9ac8547fe19b43cb…` |

- Other scripts: `capture.sh` (v2), `install-agent.sh`, `install-ssdt.sh`, `apply_config.py`,
  `verify.sh`, `rollback.sh`, `tests/run_acpiexec.sh`.
- Sources are in `src/`. `src/make-ssdt.py` generates an SSDT for any captured code.
- Full hashes are in `SHA256SUMS`.

**Build:**
- Command: `IASL=~/hackintosh/src/hp-fnkeys/acpica-2016/generate/unix/bin/iasl bash src/build.sh <out>`.
- Toolchain: Apple clang 21.0.0, SDK 26.5, iasl 20160930 (built from the local ACPICA R09_30_16
  tarball).
- Built twice in `~/hackintosh/src/hp-fnkeys`, plus once from `src/` here: identical hashes each time.

**How the agent mutes:**
- It sets `kAudioDevicePropertyMute` on the current default input.
- If the device has no settable mute, it sets input volume to 0 and later restores the saved volume.
- The event tap swallows F20 and needs Accessibility. Without it, the agent uses a listen-only tap and
  retries every 30 s.
- A Notification Center banner reports each action (`--nonotify` turns it off). The log is
  `~/Library/Logs/hpfnkeysd.log`.

## Proven vs speculative

**Proven on this machine:**
- **Mute action:** with the DMIC at -24 dBFS, `hpfnkeysd --mic-toggle` sets mute to 1 and
  `tools/mic/miclevel` reads **rms 0.00000 (-180 dBFS)**. A second toggle restores -26 dBFS.
  ArlDmic's HAL driver zero-fills its input while muted (`ArlDmicDriver.c:384`). The v2 binary toggles
  and restores the same way. The BT headset input also has a settable mute.
- **Both SSDTs:**
  - iasl 20160930: 0 errors, 0 warnings. The one remark is the empty `Package(){}`, which is
    VoodooPS2's array marker.
  - acpiexec 20160930: loaded with the live OCBOOT DSDT, the 29 firmware SSDTs and the 10 enabled EFI
    SSDTs: **0 errors, 0 exceptions**.
  - Under `osi Darwin`, `RMCF` returns the exact map; otherwise it returns 0.
  - `_OSI("Darwin")` in an added SSDT is known to work here (SSDT-HPECWAKE `ECWK._STA` = 15).
- **ocvalidate 1.0.8 on temp copies of OC and OCXE:** "No issues found" for production, probe and
  remove. The only change is one ACPI→Add entry.
- **VoodooPS2 2.3.8 source:** RMCF is merged per section, so only "Custom ADB Map" changes. A
  `LogScanCodes` change takes effect at runtime.

**Speculative until capture v2 has run:**
- Whether the mic key sends `e0 01` or `e0 02`, or something else.
- Whether dmesg shows the VoodooPS2 lines that the unified log drops.

## Install: capture first, one change per step

> **Warning:** the capture logs every key pressed while it runs. Type only what it asks for, and never
> a password.

**0. Capture v2 (changes nothing; asks for sudo once):** `zsh capture.sh`. Then read
`capture-<time>/summary.txt`.
- The steps are: type `a s d` and Return as a self-test, press the MIC key (F9 without Fn) ×3, then
  Fn+F9 ×3.
- Self-test OK, and the summary lists `e001` or `e002` with adb `80`: go to step 1.
- Self-test OK, but a different code with `=80`: make a matching SSDT, then go to step 1.
  ```
  python3 -I src/make-ssdt.py HPFNKEY src/SSDT-HPFNKEYS.dsl "<code>=5a;mic mute -> F20"
  IASL=~/hackintosh/src/hp-fnkeys/acpica-2016/generate/unix/bin/iasl bash src/build.sh /tmp/hpfn
  ```
  Copy the new AML over `SSDT-HPFNKEYS.aml`, put its sha256 into `install-ssdt.sh`, and run
  `bash tests/run_acpiexec.sh darwin`.
- Self-test OK, but no unknown code at all: the key doesn't reach PS/2. Look at the keywatch and ACPI
  sections and report back; don't install the SSDT.
- Self-test FAILED (no scan codes anywhere): use plan B (step 1B).
- `hpfnkeysd --keywatch` needs Input Monitoring for Terminal. If the summary says "needs", grant it and
  run the capture again.

**1. SSDT (one reboot, no sudo):** `bash install-ssdt.sh --check`, then `bash install-ssdt.sh`.
- It backs up both configs to `~/hackintosh/backups/config-{OC,OCXE}-prefnkeys-<ts>.plist`, copies the
  AML into `EFI/OC` and `EFI/OCXE`, adds the entry and runs ocvalidate. Then reboot.
- Check: `bin/hpfnkeysd --keywatch` in Terminal, then press the mic key; expect `key code 90`. Or run
  `zsh capture.sh` and expect `sending key e001=5a`.

**1B. Plan B, only if logging failed (one boot):** `bash install-ssdt.sh --probe`, reboot, then run
`bin/hpfnkeysd --keywatch` and press the mic key.
- The key code names the scan code: 90 → e001, 80 → e002, 79 → e008, 64 → e00b, 106 → e00c,
  105 → e078.
- Then install the production SSDT (`bash install-ssdt.sh`, which replaces the probe), regenerated
  first if the code isn't e001/e002, and reboot again.

**2. Agent (no reboot, no sudo):** `bash install-agent.sh`.
- Grant **Accessibility** to `~/Library/Application Support/hpfnkeys/hpfnkeysd`, then run
  `launchctl kickstart -k gui/$(id -u)/org.hp.hpfnkeys`.
- Check:
  - `zsh verify.sh`.
  - Press the mic key: the "Microphone muted" banner appears, `bin/hpfnkeysd --status` shows
    `mute-prop=1`, and the level in System Settings → Sound → Input stays flat.
  - Press it again to unmute.

## Rollback
- Everything: `bash rollback.sh`, then reboot. It removes the agent and every SSDT-HPFNKEYS* entry and
  AML from OC and OCXE.
- Only the agent: `bash rollback.sh agent`. Only the SSDTs: `bash rollback.sh ssdt`.
- If the mic is left muted: run `bin/hpfnkeysd --mic-toggle`, or unmute it in System Settings → Sound.
- If boot fails after an SSDT step, which is very unlikely because the table only adds a method that
  VoodooPS2 calls: pick **OCSAFE/OCGOP** (F9) in OpenCore, then run `bash rollback.sh ssdt` or copy back
  the `config-*-prefnkeys-<ts>.plist` backups.
- Remove `hpfnkeysd` from Privacy & Security → Accessibility by hand.

## Not done
- **Mic-mute LED:** the DSDT has no EC or WMI mic-LED method. On the ALC256 it probably hangs off a codec
  GPIO or COEF, which would mean sending HDA verbs through VoodooHDA. That's speculative.
- **Airplane (kept for reference, off by default):**
  - The DSDT path is `_L62` (`E523==5`) → `\_SB.HIDD.HPEM(8)` → `Notify(HIDD, 0xC0)`, on Intel HID
    INTC10CB, which has no macOS driver.
  - It is proven that macOS hands ACPI Notify to user-space IOKit interest listeners as message
    `0xe0028010` with the notify value (`tests/acpinotify-idle-20261215.log`).
  - The ProBook 4 G1i 14 has no such key, per the user.

## Sources
- systemd hwdb (HP ProBook/EliteBook/ZBook `KEYBOARD_KEY_81=micmute`; newer HP `KEYBOARD_KEY_82` mic mute): https://raw.githubusercontent.com/systemd/systemd/main/hwdb.d/60-keyboard.hwdb
- Linux atkbd scan-code numbering: https://raw.githubusercontent.com/torvalds/linux/master/drivers/input/keyboard/atkbd.c
- VoodooPS2 2.3.8 (RMCF, Custom ADB Map, LogScanCodes, ApplePS2ToADBMap.h): https://github.com/acidanthera/VoodooPS2
  (read-only copy in `~/hackintosh/downloads/voodoops2-2.3.8-src`)
- Linux intel-hid (INTC10CB, 0xC0/HDEM, event 8 = RFKILL; airplane reference only): https://raw.githubusercontent.com/torvalds/linux/master/drivers/platform/x86/intel/hid.c
- Launchpad 1966179 (airplane key on new HP machines goes through intel-hid): https://bugs.launchpad.net/ubuntu/+source/systemd/+bug/1966179
