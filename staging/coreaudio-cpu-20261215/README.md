# coreaudiod 30-54 % idle CPU: VoodooHDA output stream stalls, so CoreAudio overloads in a tight loop

Staged 2026-12-15. Nothing has been installed. The user runs `install.sh`.

## Measured before the fix (boot of 18:52, numbers taken 19:51-20:00)
- coreaudiod (pid 227): 34-37 % CPU in a steady state. CPU time went from 10:58.06 to 11:05.28 in 20 s (36 %), with about 360 idle wakeups/s. Nothing audible was playing.
- `log stream` captured 5,639 "Audio IO Overload" events in 8 s (about 700/s), each paired with
  `HALS_IOA1Engine::EndWriting: got an error from the kernel trap, Error: 0xE00002EE` (kIOReturnIsoTooOld)
  and an audioanalytics send that got rate-limited. At 19:32:54 the log system muted coreaudiod with "QUARANTINED DUE TO HIGH LOGGING VOLUME", so `log show` looks quiet after that. CPU is the metric to trust.
- The same storm (EndWriting, then quarantine) appeared in 4 of today's boots: first errors at 14:49, 16:04, 18:34 and 19:31.
- `tools/vhda-engine-status` maps the IOAudioEngine status buffer read-only. The VoodooHDA output engine shows `state=1` (running), but `fCurrentLoopCount` has been frozen at 2784 since 19:31:53, with lastLoopAge above 1,650 s. The value 2784 × 0.683 s (a 32768-frame buffer at 48 kHz) matches the run from 19:00:10 to 19:31:53 exactly.
- `tools/hda-irq-count` reads IOReport "Interrupt Statistics". It counted 0 first-level interrupts in 5 s for `HDAS 1` (the MSI vector), while other devices (GFX0, XHCI, SMC, EC0, CNVW) counted normally. The HDA controller delivers no interrupts at all.
- The power assertion `com.apple.audio.VoodooHDAEngine:pci8086,7728:0.context.preventuseridlesleep` was created for RustDesk (pid 4359). That client opened the speaker at 19:00:10 and has played digital silence since then (RTAID rms -120 dB). RustDesk also holds "Disabling display sleep".

## Root cause (proven chain; the last hardware step is inferred)
1. **Proven:** RustDesk's GUI process keeps an output IOProc open on the VoodooHDA speaker indefinitely, so the engine never stops.
2. **Proven:** at 19:31:23-54 a second client (the WebKit GPU process, Safari/web audio) started and stopped IO. coreaudiod stopped and restarted the VoodooHDA engine several times within about 30 ms. After the final restart (19:31:53) the HDA controller delivered **no interrupts at all** (IOReport 0/5 s). VoodooHDA therefore never calls `takeTimeStamp(true)`, and the loop counter and timestamp freeze.
3. **Proven from source and logs:** VoodooHDA b320ac9 embeds its own IOAudioFamily copy (the kernel prints "class IOAudioControl is a duplicate"). Its `IOAudioEngineUserClient::performClientOutput` returns `kIOReturnIsoTooOld` ("loop count too old") once the HAL's loop count is more than 5 ahead of the frozen counter, which takes about 3.4 s. `calculateSampleTimeout` also returns it when lastLoopTime is stale. Every IO cycle then fails. The HAL treats each failure as an overload, re-anchors and retries at once, so coreaudiod loops at about 700 failures/s indefinitely. That is the 30-54 % CPU, the extra P-core load, the heat and the battery drain. Audio on the internal speaker is probably broken while this is happening; the user should confirm.
4. **Inferred, not proven without register access:** the interrupt loss is the classic HDA + **MSI** lost-edge problem. MSI is edge-like: the controller sends a new message only when INTSTS.GIS goes from 0 to 1. If any status bit is left set during a stop/start race, no MSI ever fires again. Two weaknesses in the VoodooHDA code make this possible:
   - `handleStreamInterrupt()` returns early without clearing SDSTS when the channel is flagged not-running.
   - `handleInterrupt()` never re-reads hardware INTSTS before returning. Linux's `azx_interrupt` does re-read it, looping up to 10 times.

   Linux snd-hda-intel documents `enable_msi=0` as the standard workaround for HDA controllers that misbehave with MSI.

These were ruled out as the cause:
- **Mic/DMIC:** the VoodooHDA input engine is in state 0. ArlDmic/arldmicd uses 0 % CPU and ran only during the 19:31 WebKit session.
- **hpfnkeysd:** 0 % CPU and holds no IO.
- **Siri:** no input IO from corespeechd.
- **Buffer size:** 32768 frames is large, not tiny.
- **Bluetooth XPC flood:** absent this boot.

## The fix (one change, Info.plist only)
`kext/VoodooHDA_BL.kext` contains the **installed** binary (fa9cb9cc, unchanged) and the installed Info.plist (8e75f454) with exactly one change: `AllowMSI` true -> **false**. VoodooHDA reads this key in `start()` (VoodooHDADevice.cpp:308). `findInterruptIndex()` then uses the PCI pin interrupt, index 0 = io-apic IRQ 16, level-triggered, already present in `IOInterruptSpecifiers`. A level-triggered line stays asserted while any status bit is set, so a missed edge cannot leave the controller without interrupts.

Risk: low. If INTx is not routed, the symptom is no VoodooHDA audio. Roll back, or boot the OCSAFE/OCGOP entries, which are left on MSI.

### Install (user, one change per boot)
```
zsh ~/hackintosh/usb/coreaudio-cpu-20261215/install.sh status
zsh ~/hackintosh/usb/coreaudio-cpu-20261215/install.sh install    # EFI/OC + EFI/OCXE Info.plist only, with backups to ~/hackintosh/backups
# reboot
zsh ~/hackintosh/usb/coreaudio-cpu-20261215/verify.sh
```
The script refuses to run if the binary is not fa9cb9cc or the current plist is unknown.

**Conflict note:** `usb/hdmi-audio-20261215/voodoohda/install-voodoohda.sh kext` copies a kext whose Info.plist has `AllowMSI=true`. If that build is installed later, set `AllowMSI` to false in it too.

### Verify after reboot
- `"AllowMSI" = No` in ioreg.
- `hda-irq-count` shows an **`HDAS 0`** subgroup that counts while audio plays (about 1.5/s per running stream).
- `vhda-engine-status`: the loop count advances while state=1.
- coreaudiod below about 3 % at idle, with 0 EndWriting lines.
- Stress test: keep RustDesk open, then start and stop a YouTube video in Safari 5-10 times. The loop count must keep advancing and coreaudiod must stay low.

### Rollback
`zsh install.sh rollback` restores Info.plist 8e75f454 in OC and OCXE. Alternatively, pick OCSAFE/OCGOP in the OpenCore picker.

## Immediate relief without a reboot (user action; the agent did not touch other processes)
- Quit RustDesk's GUI window (pid 4359) when it is not in use. The engine then stops, the HAL loop ends, and the sleep assertion is released. RustDesk's open silent stream also prevents idle sleep. The next engine start does a full stream reset, which may or may not restore interrupts.
- If CPU stays high: `sudo killall coreaudiod` (restarts the daemon). Rebooting always clears it.

## Possible follow-up (not built)
Harden the VoodooHDA source in case INTx is unavailable:
- clear SDSTS unconditionally in `handleStreamInterrupt`;
- re-read INTSTS and loop at the end of `handleInterrupt`;
- add a watchdog timer that calls `takeTimeStamp(true)` from LPIB wrap detection when a running engine has received no wrap interrupt for 2× the buffer period.

## Files
- `kext/VoodooHDA_BL.kext`: installed binary plus the AllowMSI=false plist. The binary's SHA is checked by `install.sh`.
- `Info.plist.installed`: the original plist (8e75f454), used for rollback.
- `install.sh`, `verify.sh`: run by the user. `verify.sh` is read-only.
- `tools/vhda-engine-status.c`, `tools/hda-irq-count.c`: read-only probes, no sudo. Build with
  `clang -O2 -o vhda-engine-status vhda-engine-status.c -framework IOKit -framework CoreFoundation` and
  `clang -O2 -o hda-irq-count hda-irq-count.c -framework CoreFoundation -F/System/Library/PrivateFrameworks -lIOReport`.
- `evidence/`: probe output from before the fix, coreaudiod IO events for this boot, a 2-day summary, and the tail of the live storm log.

## Sources
- Linux HD-audio notes (MSI is the default, `enable_msi=0` is the workaround for controllers that lock up or misbehave): https://docs.kernel.org/sound/hd-audio/notes.html
- VoodooHDA changelog mirror (the AllowMSI key; MSI forced off for Nvidia): https://awesome.ecosyste.ms/projects/github.com%2Fwarexify%2Fvoodoohda
- snd_hda_intel MSI interrupt-storm report and the enable_msi=0 advice: https://bbs.archlinux.org/viewtopic.php?id=293729
