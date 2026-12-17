# VoodooHDA_BL x3k-a1 (3.7.1) — stop the 10 s codec poll during sleep, throttle diag verbs

Installed: OCXE `VoodooHDA_BL.kext` aaf007d6 (x3k, Kernel->Add in OCXE config). New: **9aca80aa** (built twice, same sha).
Source: `~/hackintosh/src/kext-audit/VoodooHDA_BL` (copy of `~/hackintosh/src/hdmi-audio-x3/VoodooHDA`, upstream
CloverHackyColor/VoodooHDA b320ac9 + late-probe + x3..x3k). Repro gate: unmodified tree rebuilds aaf007d6 exactly.
Build: `SRC=~/hackintosh/src/kext-audit/VoodooHDA_BL OUT=<dir> PLIST=~/hackintosh/src/kext-audit/VoodooHDA_BL/Info.plist.audit bash ~/hackintosh/usb/hdmi-audio-x3-20261215/voodoohda/build-voodoohda-bl.sh`
(plist = installed plist with CFBundleVersion 3.7.1). Imports unchanged (`nm -u` identical).

## Bug (code-proven; runtime effect during sleep not yet measured)
- With `vhda-lateprobe=2` (set) `initHardware` arms `mTimerSource` on VoodooHDA's **own workloop**: 2 s for 5 min, then
  **every 10 s forever**. Each tick: `intelHdmiPollPresence` (pin sense for the 4 HDMI slots), `intelUnshareAll`
  (~24 verbs), `intelHdmiPublishState` (diag readout, ~150 verbs: 4 pins x (sel/ctl/amp/cvt + 12 output nids + 4
  device entries)), `headsetMicPoll` + `analogJackPoll` (~25 verbs + Realtek coef reads). About 200-250 codec verbs a tick.
- `suspend()` (system sleep, from IOAudioDevice's power path) puts the codecs in D3 and resets the controller
  (CRST=0, CORB/RIRB stopped), but **never stops the timer**, so it keeps running through sleep. With the
  link in reset, every verb in `sendCommands` busy-waits 10 retries x 200 x 10 us = **up to 20 ms** with mLock held.
  250 verbs is about 5 s of CPU spinning per tick, then a 10 s re-arm: a core can spin for about 1/3 of the sleep time
  and the HDA MMIO keeps getting poked. That fits "package never leaves PC0" with one core awake (speculative until measured).
- Also `suspend()` returned with mLock held if `resetController` failed (stock bug).
- Awake idle: the diag readout alone is ~150 MMIO verb round-trips every 10 s for an ioreg string nobody reads.

## Evidence on the running system
- `ioreg -r -c VoodooHDADevice`: `VoodooHDA-HDMI` / `VoodooHDA-Analog` are rewritten by the poll (scan[...], coef46 ...).
- boot-args contain `vhda-lateprobe=2`, so the 10 s timer is armed. VoodooHDA's IOLog does not reach the unified log
  here, so TIMEOUT lines during sleep can't be seen in `log show`. A sleep test with this build is the proof (below).

## Fix (default on; `vhda-sleepfix=0` = exact x3k behaviour)
- `suspend()`: set `mHwSuspended` and cancel the timer under mLock. The timer action, `intelHdmiPollPresence` path and
  `headsetMicPoll` check the flag (also after taking mLock, since the timer runs on a different workloop) and don't re-arm.
- `resume()`: clear the flag and re-arm after 2 s (if the timer is enabled).
- The re-arm uses `setTimeout(kIOTimeOptionsWithLeeway, T, 20 % of T)` so the kernel can coalesce it.
- `intelHdmiPublishState` (diag only) runs once a minute (every 6th tick), always during the late-probe window and on
  the first tick after start or wake. Hotplug/presence polling stays at 10 s.
- `suspend()` releases mLock on the error path.

## Risk
Low. Hotplug detection is unchanged. After wake the first poll comes 2 s after `resume()` (it used to come whenever the
old timer next fired). If a display is plugged during sleep it is found on that first tick. `VoodooHDA-HDMI` in ioreg
now updates once a minute.

## Verify (after the install boot)
1. Audio: speaker, headphone, HDMI/DP out, internal mic (ArlDmic) all work as before. `ioreg -r -c VoodooHDADevice | grep VoodooHDA-HDMI` updates within 1 min.
2. Battery lid sleep 15-30 min, then `after-sleep-report.sh` within 10 min of wake: compare PC2/PC6/PC10 + drain against
   the 16:3x baseline (~8 W). Sound must still work after wake (speaker + HDMI hotplug).
3. A/B: add `vhda-sleepfix=0` to boot-args to get x3k behaviour with the same binary.

## Install / rollback
`bash install.sh` (OCXE only, backs up the old kext + config to ~/hackintosh/backups, checks sha, ocvalidate).
`bash rollback.sh` restores aaf007d6. One change per boot.

## Forks considered (2026-12-16)
| Fork | Last push | What it has | Used? |
|---|---|---|---|
| CloverHackyColor/VoodooHDA (upstream) | 2026-10-23 | after our base b320ac9 only d9e642d "set version for BL" | nothing to port |
| new-green/VoodooHDA-SOF | 2026-12-03 | ADL DMIC via SOF, profile catalog/NHLT parser; no sleep/timer handling | no (DMIC handled by ArlDmic) |
| watchthelight-labs/WTLAudio | 2026-11-26 | VoodooHDA 3.7.0 LE patch for ALC257 on ARL-HX 8086:7f50 (layout/pin) | no power fixes |
| change-48/ALC256-ARROWLAKE-HDA | 2026-11-10 | AppleHDA route for ALC256 on 8086:7728 (source of our plist) | n/a |
None of them stop VoodooHDA timers across sleep. The poll timer is our own x3 addition, so no upstream has this fix.
