# vhda-pm-20261220: VoodooHDA 3.7.5d2, idle codec power management (staged, NOT installed)

Build: `bash build.sh <outdir>` (x3 + 3 patches = 3.7.5d1 sources, + `src-patch/voodoohda-vhda-pm-d2-vs-x3n.patch`, + marker
`vhda-pm-20261220`). Two builds give the same sha. Kext binary sha256 fc1a1d24...c9fc8e (see SHA256SUMS). CFBundleVersion 3.7.5d2.
Info.plist.pm = d1 plist + `com.apple.kpi.bsd 9.0.0` (needed for the sysctl symbols). Checked: `kmutil print-diagnostics`
"Dependencies: OK" (the ownership lines there are only because the copy is not root-owned), codesign ok, marker string present,
new undefined symbols vs d1 = `_sysctl_*`, `_sysctl__debug_children`, `_absolutetime_to_nanoseconds` (all in BSD/mach KPI).

## What the driver did before (code reading, Parser.cpp powerup(), VoodooHDADevice.cpp suspend()/resume())
Proven by code, not measured: AFG and every node sit in D0 from parse until suspend; D3 only at system suspend, for non-audio FGs
and in relinkForLateCodec. No idle D3 on the AFG, no D3 on unused DAC/ADC/mixer/pin, the controller never idles (no link reset,
no PCI D3). The driver has no power-state read/log and no user-client query, so the live state was not read; IOPM shows only the
two IOAudioFamily sleep/wake states. Linux does: snd_hda_codec power_save (AFG D3 after N s, 100 ms depop delay first, EAPD off
and pin ctl 0 first via alc_shutup/alc_suspend, wait for ACT==D3, restore on D0), codec_power_filter/power_save_node (unused nodes
D3, only with a quirk on Realtek), runtime PM of the controller (CORB/RIRB stop, link reset, PCI D3hot). This patch does the first
and (level 2) part of the second. NOT done: controller D3 / link reset (needs unsol/WAKEEN jack handling, higher risk).

## Behaviour (sysctl `debug.vhda_pm.*`, all runtime; boot default enable=0 = identical to d1)
- `enable` 0 off, 1 = Realtek AFG D3 after `idle_ms` (default 3000, 500..600000) with no running stream, 2 = also unused nodes D3 while awake.
- `status` string: state D0/D3, entries, wakes, fails. `version` 2.
- Idle entry (pmEnterIdleLocked, timer on the driver workloop): output-pin EAPD off, output pin ctl 0, 100 ms depop wait, AFG D3, poll
  GET_POWER_STATE until ACT==D3. If it does not report D3: undone and `enable` forced to 0 (log line "AFG did not report D3").
- Wake: channelStart() (before the stream is programmed), the HP unsolicited event and the mic-LED action (via the timer, 1 ms),
  and `enable=0`. Wake = AFG D0 + wait ACT==D0, then the same sequence resume() uses after a codec reset: powerup(), applyAppleALCWakeVerbs,
  audioCommit (amps, selectors, pin ctl, EAPD), mixerResume per PCM device (OSS levels), switchInit/switchHandler, mic LED re-applied,
  rtk headphone init redone. System suspend/resume are untouched: suspend() stops the pm timer, resume() clears the idle state (resume already powers everything up).
- Never idles while: a stream runs/starts, the mic LED is lit (GPIO state is lost in D3, same as Linux gpio_led_power_filter), the late
  probe runs, or the sleep hook is active. The Intel HDMI codec and the controller are never touched. Verbs are not sent while idle
  (headsetMicPoll, mic-LED poll write skip; the 10 s poll's HDMI presence part only talks to the Intel codec).
- Level 2 skips pins with a physical connection, pin 0x1a (mic LED VREF), vendor/beep/power widgets.

## Default: OFF (decision)
The resume path is correct by construction (it is the resume() sequence, which already restores this codec after a full codec reset
every sleep), but it has never run on this machine and a pop or a codec that stays quiet after D3 cannot be ruled out from code.
Try: `sudo sysctl debug.vhda_pm.enable=1`; play a sound (a short click at start is the thing to listen for), wait 4 s, `sysctl debug.vhda_pm.status`
must show state D3 and wakes rising when audio starts. Internal speaker, headphones and mic must work after each wake; if not:
`sudo sysctl debug.vhda_pm.enable=0` (wakes and restores the codec; no reboot needed).

## Expected saving (estimate, unmeasured)
An idle ALC256 AFG in D0 is on the order of 10-30 mW; D3 should save roughly that, plus the amp/pin bias. Realistic total 0.01-0.03 W
(~0.1-0.3 % of a ~10 W idle). Controller D3 (not done) would add little more. Measure before keeping it (powermetrics is not available for the codec).

## Risks
- Pop/click on wake (EAPD is switched after the amps are restored by audioCommit/mixerResume; on this codec EAPD 0x02 is on the SPK pin 0x14 and HP 0x21).
- Codec silent after wake if a coefficient/vendor setting outside the replayed set is lost in D3 (ALC256 coefficients are not replayed except rtk hp init and mic LED). Wake from channelStart waits for ACT==D0, a verb failure only counts `fails`.
- A mixer change while idle is sent to a D3 codec (may be dropped); mixerResume replays the stored OSS levels on wake. Jack plug while idle: HP unsol wakes the codec, the plug state is then re-read by switchHandler.
- Wake adds IOSleep up to ~tens of ms to the first stream start (coreaudio may glitch the first buffer).

## Install (owner, sudo; needs usb-audio-20261220 step 1 done, installed VoodooHDA sha 40d9dfa6)
    sudo zsh ~/hackintosh/usb/vhda-pm-20261220/install-aux.sh   # checks old sha, rebuilds ONLY the Aux KC, requires XeGfx 0.0.52 + VoodooHDA 3.7.5d2 in it
    reboot, then: kextstat | grep -i voodoohda ; sysctl debug.vhda_pm.status
Rollback: `sudo zsh ~/hackintosh/usb/vhda-pm-20261220/rollback.sh` then reboot (restores the saved Aux KC and the d1 kext).
