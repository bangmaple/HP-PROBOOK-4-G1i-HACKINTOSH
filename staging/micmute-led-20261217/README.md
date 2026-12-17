# HP mic-mute key LED (orange) follows the macOS microphone mute

Status: built and staged, **not installed**. One unknown is left: which of the five known HP ALC236 LED wirings this
board uses. `micledd --test` answers it on the hardware in about a minute, with no reboot.

## What it does
- **VoodooHDA_BL x3m** `51560e4744d955d59ed89d144be312b1cce458fd53e273172fed1d3588fc914a` (CFBundleVersion 3.7.3) is
  x3l 1be16e71 plus one user-client action. The action switches the mic-mute LED on the Realtek ALC236. The kext re-applies
  the LED after a wake, because the codec reset clears it. Nothing else changes: no LED verb is sent until something calls
  the action.
- **micledd** `eafe5a35559146103bbf5516213021e8cfc344b5fdb79f22f27a3645ef6b7240` is a LaunchAgent. It watches the
  **default input device**: mute property 1, or input volume 0 if the device has no mute (the same rule hpfnkeysd uses).
  It sets the LED **steady on** while the input is muted and off when it is live.
  The internal mic is the Intel DMIC (ArlDmic), not a codec input, so the kext alone cannot know the mute state. With this
  design the LED follows every mute path: the F9 mic key (hpfnkeysd), apps, a headset mic, a USB mic.
- hpfnkeysd is **not changed**. A rebuilt hpfnkeysd would get a new ad-hoc cdhash and lose its Accessibility grant.
  micledd needs no TCC permission, because reading a mute property is not recording.
- "Flashing": HP's Windows driver keeps the mic-mute LED steady on while muted, and so do Linux and this kit. Blinking
  could be added in micledd, but nobody asked for it.

## Evidence (what is proven, what is not)
- Proven: the PCI SSID is **103c:8dea** (`ioreg`, HDA controller 8086:7728). The ALC236 has **3 GPIOs**
  (`GPIO: 0x40000003 NumGPIO=3`). **Pin 0x1a** is unconnected (config 0x411111f0) and VREF-capable (pin cap 0x3724), with pin
  ctl 0. Source: `usb/hdmi-audio-20261215/evidence/vhda-msgbuffer.txt`. So both of the usual mechanisms exist on this codec.
- Proven: the LED is **not** in ACPI or WMI on Windows. The installed HP Realtek extension INFs on the Windows partition have
  no LED keys. The only Windows INF that names 8DEA is `IntcDMicExt_HP.inf` (Intel DMIC APO), which has no LED settings either.
  On HP ALC236 laptops the codec driver sets the LED (Linux does the same).
- Not proven: **103c:8dea has no entry in Linux** (torvalds master `sound/hda/codecs/realtek/alc269.c`, fetched 2026-12-17;
  also not in the 6.x `patch_realtek.c` in `downloads/linux-patch-hdmi-20261215`). Its SSID neighbours are the same 2025 HP
  business generation:
  - 8dec/8ded "EliteBook 640 G12", 8dee/8def "660 G12", 8df0/8df1 "630 G12", 8dfc, 8dfe, 8df7 use **ALC236_FIXUP_HP_GPIO_LED**
    (mic LED = GPIO0 high).
  - 8dfb/8dfd/8e0d "EliteBook 6 G1a" (AMD) use **ALC236_FIXUP_HP_MUTE_LED_MICMUTE_VREF** (pin 0x1a VREF).

  So the default is **mode 1 (GPIO0 high)**. Run `micledd --test` to confirm it.
  Windows also has `hdx_hpext_apot_103c8dec` (the 8DEC/8DED extension) installed, which suggests that family.

Modes, as Linux implements them (alc269.c):
| mode | Linux fixup | write |
|---|---|---|
| 1 | ALC236_FIXUP_HP_GPIO_LED, `alc_fixup_hp_gpio_led(codec, action, 0x02, 0x01)` | GPIO mask/dir bit 0 set, data bit 0 = 1 when on |
| 2 | ALC236_FIXUP_HP_MUTE_LED_MICMUTE_GPIO (micmute_led_polarity 1) | same, data bit 0 = 0 when on |
| 3 | ALC236_FIXUP_HP_MUTE_LED_MICMUTE_VREF, `alc236_fixup_hp_micmute_led_vref` | pin 0x1a ctl VREF bits = 4 (VREF80) on / 0 (Hi-Z) off |
| 4 | ALC236_FIXUP_HP_MUTE_LED, `alc236_fixup_hp_coef_micmute_led` | coef 0x35 bits 3:2 = 2 on / 1 off |
| 5 | ALC236_FIXUP_HP_MUTE_LED_MICMUTE_COEF_INV | mode 4 inverted |

The first write in a mode saves the register. Switching modes, or `micledd --off` (mode 0), puts it back, so `--test`
leaves nothing behind. The speaker-mute LED: this keyboard has no speaker-mute LED, and macOS has no speaker-mute key LED
path. It was not done.

## Kernel change (src-patch/voodoohda-x3m-vs-x3l-1be16e71.patch, about 190 lines, 3 files)
- `Shared.h`: action `0x4d4c0000 | mode<<8 | state` (state 0 off, 1 on, 2 read only). The low byte is never 0x40/0x50/0x60-0x7f.
  An **older VoodooHDA (x3l) answers kIOReturnBadArgument and touches nothing**. This was tested live on the installed x3l:
  `micledd --status` returned `call failed 0xe00002c2`.
- `handleAction` (runs in the command gate, then takes mLock, the same order as the existing SetMixer action): validates
  mode 0..5 and state 0..2, writes the LED, reads back GPIO mask/dir/data, pin 0x1a ctl and coef 0x35, and publishes ioreg
  `VoodooHDA-MicLED`. While asleep it stores the request and marks it dirty.
- `resume()` marks the LED dirty, and the 10 s poll timer (under mLock, not while suspended) re-applies it.
- Kill switch: boot-arg **`vhda-micled=0`**. Every LED call is refused (kIOReturnNotPermitted) and x3m behaves exactly like x3l.
- It only acts on the first Realtek (vendor 0x10ec) audio function group. It never touches the Intel display codec.

## Reproducible build
`bash build.sh <outdir>` copies `~/hackintosh/src/hdmi-audio-x3/VoodooHDA` (x3k), applies the x3l patch and then the x3m
patch, and builds with the x3 build script (SDK Kernel.framework, LTO) plus clang for micledd.
- Gate: the unmodified x3l tree rebuilt to **1be16e71**, the same bytes as the installed EFI kext.
- x3m was built twice through `build.sh` in fresh temp
  dirs. The results were identical: 51560e47 and eafe5a35. `nm -u` matches x3l, so no new kernel imports.
- `SHA256SUMS` covers the kext, micledd, sources and build.sh.

## Install (user; one change per boot)
1. `zsh install.sh kext`. It backs up both profiles' kext and config to `~/hackintosh/backups/micmute-led-<ts>`, copies x3m into
   EFI/OC + EFI/OCXE, checks the sha and runs ocvalidate. No config.plist change. **Reboot.**
2. `zsh install.sh status` must show `51560e47 (x3m)` in both profiles and `3.7.3` running.
   Check audio as usual: speaker, headphone, HDMI, internal mic.
3. `~/hackintosh/usb/micmute-led-20261217/bin/micledd --test`. For each mode it turns the LED path on and asks "lit?". On "y"
   it turns it off and asks "dark?". At the end it prints `RESULT: mode N` and restores the registers.
4. `zsh install.sh agent N` (N from step 3; default 1). No reboot.

## Verify
- Press the mic-mute key (F9). The banner says "Microphone muted" and the LED is **on**. Press again: unmuted, LED **off**.
- `tail ~/Library/Logs/micledd.log` shows `input <id> muted -> LED on (mode N, gpio ..)`.
  `ioreg -rc VoodooHDADevice -w0 | grep MicLED` shows the readback.
- Lid sleep 1 min, wake: the LED state is the same as before the sleep (re-applied within about 2-10 s of wake).
- Reboot with the mic muted: the LED comes on after login. CoreAudio keeps the mute; the agent pushes it at start.

## Rollback
- LED only: `zsh install.sh agent-remove` (registers restored, no reboot).
- Everything: `zsh install.sh rollback`. This removes the agent and puts x3l 1be16e71 back into OC + OCXE. Reboot.
  Or keep x3m and add boot-arg `vhda-micled=0`.

## Not done / risks
- If no mode lights the LED, the LED is not on the codec. Next would be HP WMI or EC, but nothing in Windows' INFs points there.
- Mode 1/2 drive GPIO0 as an output. On the sibling boards that is the mic LED. `--test` restores the original
  mask, dir and data afterwards.
- The LED is dark before login and at the login window (no user agent yet). Linux has the same behaviour without a
  capture stream.

Sources: Linux `alc269.c` (https://raw.githubusercontent.com/torvalds/linux/master/sound/hda/codecs/realtek/alc269.c);
ALC236 MICMUTE_VREF background (https://lore.kernel.org/all/20211114185310.876BFF80272@alsa1.perex.cz/T/,
https://lists.ubuntu.com/archives/kernel-team/2021-July/122233.html); EliteBook X G1i GPIO LED quirk
(https://gitlab.freedesktop.org/isinyaaa/linux/-/commit/f7ac570d0f026cf5475d4cc4d8040bd947980b3a).
