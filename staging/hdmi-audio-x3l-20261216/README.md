# VoodooHDA_BL x3l (1be16e71): headphone + output switching silences speaker and headphone; sleep quiesce

Base: x3k **aaf007d6**, installed in OC and OCXE. Source `~/hackintosh/src/hdmi-audio-x3/VoodooHDA`. The repro gate passes: the
unmodified copy rebuilds aaf007d6 exactly.
New: **1be16e7171c9824bd4306cba2cb19b8b59a705a451b3fdaef467310b44d2f0e0**, CFBundleVersion 3.7.2. Built twice in
`~/hackintosh/src/vhda-x3l`, same sha both times, and a third time from the patch by `build-x3l.sh` in another directory. `nm -u` is the
same as x3k. The kext is ad-hoc signed. Info.plist is the installed one (AllowMSI=false) with only CFBundleVersion changed.
x3l includes the kext-audit change x3k-a1 (sleep fix). See `src-patch/included-kext-audit-x3k-a1.patch`.
Full diff vs x3k: `src-patch/voodoohda-x3l-vs-x3k-aaf007d6.patch`.

## User bug
"When the headphone is plugged in and I switch between the audio outputs, then both the internal speakers and the headphone
are silent."

## Root cause (proven from code; the trigger on this machine still needs the capture)
1. **The speaker/headphone output and the "Headset Microphone" input share one VoodooHDA pcmDevice.**
   `createPcms()` (Parser.cpp) pairs one analog play assoc with one analog rec assoc: numPcmDevices = max(1,1) = 1.
   So the output engine (DAC 0x02 → pins 0x14 speaker / 0x21 HP) and the combo-jack mic engine (pin 0x19 → ADC 0x08)
   both call `audioCtlOssMixerSet()` on the same mixer state.
2. The installed Info.plist turns on **VoodooHDAEnableVolumeChangeFix** and **VoodooHDAEnableMuteFix** (ioreg shows both Yes).
   - VolumeChangeFix: every volume change on any engine sets **all 25 OSS levels** to the new value. That includes VOLUME and
     PCM, which feed the DAC 0x02 amp (88 steps) and the mute amps of pin 0x14 and pin 0x21. It also includes OGAIN, which
     clears EAPD at 0. So when CoreAudio sets the **input volume of "Headset Microphone"**, it sets the speaker and
     headphone level to the mic gain. A mic level of 0 mutes the DAC and drops EAPD.
   - MuteFix: mute sets **SOUND_MIXER_PCM = 0**, which is an output level. A **mute on the Headset Microphone** therefore
     mutes the DAC that both the speaker and the headphone use. Unmute restores PCM to the *mic* gain.
     `oldOutVolume*` and `oldInputGain` start at 0, so an unmute that comes before any volume change restores 0, which is silence.
3. Why it needs the headphone: x3d hides the Headset Microphone engine unless a headset is plugged in. Only while it
   is visible does CoreAudio restore and set its volume and mute: when the device appears, when the default input or
   output changes, or when an app (call/remote-desktop) mutes the mic. That clobbers the shared output level. Afterwards
   the output volume slider still shows the old value, so moving it does not obviously help. After unplugging, the clobbered
   level stays, so the speaker is silent too. This matches "both silent". It may also explain the older report
   "headphone not audible unless the internal speaker...".
4. Things this does NOT come from (checked in code): converter or stream setup. Speaker and HP are both traced to DAC 2 and
   the stream setup is redone on every start. The x3k Intel converter unsharing only touches the display codec (cad 2).
   The jack switch (`hpSwitchHandler`) uses forcemute on the pin amps and is independent of the OSS levels.

What is still speculative: which CoreAudio action fires the mic-engine volume/mute on this machine. `capture-hp-switch.sh`
records the headset-mic engine's volume and mute control values at every step, together with VoodooHDA-Analog (DAC/pin
amp mute bits, EAPD, stream). If the mic-engine values change at the step where sound stops, this is confirmed.

## Fix (x3l, only with vhda-lateprobe, default on; `vhda-x3l=0` = exact x3k volume/mute code)
- VolumeChangeFix loop: an output engine sets only the playback OSS levels (VOLUME, PCM, OGAIN, ALTPCM, BASS, TREBLE,
  SYNTH, PHONEOUT). An input engine sets only the others (MIC, RECLEV, IGAIN, IMIX, SPEAKER/beep, LINE...).
- MuteFix only on output engines. An input engine mutes and unmutes its own MIC level.
- `oldOutVolumeLeft/Right` and `oldInputGain` start at the control's initial value instead of 0.

## Sleep fix (coordinator request; kext-audit x3k-a1 + one addition; `vhda-sleepfix=0` = x3k behaviour)
- `suspend()` cancels the 10 s poll timer and sets `mHwSuspended`. The timer action, `headsetMicPoll` and the presence
  poll return without sending verbs while suspended. `resume()` re-arms the timer after 2 s, with 20 % leeway.
- `suspend()` no longer returns with mLock held when `resetController` fails (stock bug).
- The diag readout `VoodooHDA-HDMI` (~150 verbs) runs once a minute, not every tick (always during the late-probe window).
- x3l addition: `sendCommands()` returns HDAC_INVALID immediately while suspended **and** the link is in reset
  (GCTL.CRST=0, or reads all ones in D3). Before, each verb could busy-wait up to 20 ms with mLock held. `suspend()`'s own D3 verbs
  (link still up) and `resume()` (after `resetController` sets CRST) are not affected.

## Files
| file | what |
|---|---|
| `kext/VoodooHDA_BL.kext` | x3l, 1be16e71 |
| `install-x3l.sh` | `status`, `install` (OC + OCXE; backs up kexts and configs to ~/hackintosh/backups/vhda-x3l-<ts>; sha check; ocvalidate), `rollback` |
| `capture-hp-switch.sh` | guided read-only capture (works on x3k and x3l) |
| `tools/caquery` (+ `.c`) | read-only CoreAudio dump: devices, default in/out, data source, volume, mute, running (Bluetooth UIDs redacted) |
| `build-x3l.sh`, `src-patch/` | reproduce 1be16e71 from the x3k tree |
| `evidence-baseline-1216-1819-x3k/` | snapshot on x3k, HP unplugged, speaker default (vol 1.0, mute 0, HP amp muted by the jack switch, EAPD on) |

## User test (one change per boot)
0. Optional, on x3k first: `zsh capture-hp-switch.sh`. Reproduce the bug when it asks you to switch. This is the proof of the root cause.
1. `zsh install-x3l.sh install`, then reboot (OC or OCXE; no config change, no new boot-arg).
2. After boot: `zsh install-x3l.sh status` must show 1be16e71 in both profiles and "3.7.2" loaded.
3. `zsh capture-hp-switch.sh`: plug in the headphone, switch outputs back and forth, unplug. Each step must say
   heard=h (headphone) or y (speaker) as appropriate.
4. Also check that HDMI/DP audio, internal mic (ArlDmic) and headset mic still work. Then lid sleep 15 min, wake, and confirm the
   speaker works and a display hotplug is still found within about 10 s.
5. A/B without changing the kext: boot-arg `vhda-x3l=0` (old volume/mute logic) or `vhda-sleepfix=0` (old timer).
   Mind the 1023-byte boot-args limit.

## Rollback
`zsh install-x3l.sh rollback` puts x3k aaf007d6 (from `~/hackintosh/usb/hdmi-audio-x3-20261215`) back into OC + OCXE,
then reboot. OCSAFE/OCGOP are never touched.
