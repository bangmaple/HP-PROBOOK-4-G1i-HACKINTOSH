# AC unplug stall, suspect 3: HPECWake charger-event replay. Result: HPECWake does nothing at a runtime unplug. No kext change staged.

Date 2026-12-17. Running kext at the 00:57:53 unplug: HPECWake 1.2.1, sha256 `8724c44bb380...` (boot 00:31:45; the
1.2.2 `13fd7551` was copied into EFI/OCXE at 01:26, after the event, and is not loaded yet).

## Reproducibility gate (done)
Source `~/hackintosh/src/kext-audit/HPECWake` (1.2.1) was copied to `~/hackintosh/src/ac-unplug-20261217/hpecwake/` and
built twice:
`MAC_KERNEL_SDK=~/hackintosh/downloads/battery-info-kextdeps-20261215/MacKernelSDK OUT_DIR=<dir> bash build.sh`.
Both builds give `8724c44bb3801441971fb8ac8cb9a33dc76714c47fb1d3338c6687090af32941`, the same as the installed binary
(backup in `usb/hpecwake-122-20261217/installed-backup-OCXE-20261217-012637`). So the source below is what ran.

## What HPECWake runs on an AC -> DC change while the machine is awake (proven from source, HPECWake.cpp 1.2.1)
- `notifyHandler` (l.220-231) is the only code reached. ACPI `Notify(AC, 0x80)` from the firmware's own `EC0._Q06`
  arrives as a general-interest message. The handler does 2 plain stores and 2 atomic ops (`fNotifyLast`,
  `fNotifyMask`, `fNotifyTotal`). It does not evaluate ACPI, touch the EC, start a timer or log.
- The timer path (`timerFired` -> `replayDrainedQueries` (Q06/Q09 replay, l.517-533), lid check, `resleepPoll`) is armed
  only by `onWake` (l.512). `onWake` runs only after `onSleep` armed it for an S0ix sleep (`fArmed`, l.454, l.499).
  It never runs on a plug or unplug while awake.
- The ECRI-tail boot replay (`runReplay(1)`, l.177-185) is a one-shot timer at boot plus up to 15 retries. Status:
  `replays=1 ... at 7149 ms`, so it finished 7 s after boot.
- `runReplay(2)` (TM06 -> PT04 -> GSWS SW-SMI) and `runReplay(3)` (`EC0._Q06`) run only on a root write of
  `debug.hpecwake.replay` (l.34-44). The only automatic writer is the CoreMonitor helper's autoclamp
  (`cmhelper.c` `gpu_clear_clamp`). It fires only when `act <= 200 MHz && min >= 800` holds on 2 periodic ticks in a
  row (>= 15 s apart), at most once per 120 s, and then logs "clamp clear". `helper.log` has no such line, so it did not run.
- The resleep logic (`resleepPoll`) runs only in `fPhase 1` after an armed EC wake. The system was fully awake (frames
  flowing).
- 1.2.2 (staged for the next OCXE boot) only adds the IOKit busy-snapshot timer, armed in `onWake`. `notifyHandler` is
  unchanged.

## Log evidence
- `evidence/kernel-005750-005802.txt` has no HPECWake line between 00:57:50 and 00:58:02. `runReplay` always IOLogs
  ("HPECWake: replay ...").
- `sysctl -n debug.hpecwake.status` (read 2026-12-17, same boot): `replays=1 ... at 7149 ms` (boot only),
  `notify totals ... AC 2` (only counted), `qreplay on 6 last Q09` (replays after S0ix wakes, not at the unplug).

## What does run SMIs at the unplug: the firmware's own `EC0._Q06` (stock DSDT, not HPECWake)
From `~/hackintosh/src/acpi-split/results/disasm/pristine.dsl`:
- `_Q06` (l.50086): `PWUP`, `EC12`, `Notify(AC,0x80)`, `G472`, `IETM.ODVP` + `Notify(IETM,0x88)`, then
  `UDTS(One, Zero)` (l.50131).
- `UDTS` (l.50427): `DDPL` (MCHBAR PL1/PL2 writes, HP-NOTES 12-15), `PT02`, `TM06`, `TM07`.
- `TM06` (l.66747) -> `EC0.PT04(0x2D|0x41)` (l.67279) -> `GSWS(0xB1/0xB6/...)` (l.52518). That is an SW-SMI through
  the APM port. All CPUs stop while the SMI handler runs. HP-NOTES 12-15 18:4x: on unplug this SMI lowers PL4 from 120 W to 80 W.
- AppleACPIPlatform runs `_Q06` for the EC SCI. HPECWake cannot defer it without removing the AC notify and the
  firmware's PL4/DPTF update. Any such change belongs in an SSDT/ACPI patch, not in HPECWake.

## Timing note (speculative)
The frame rate falls before macOS sees the unplug: X8 reports 30 frames in the second ending 52.550, then 8 frames
in the second ending 53.560. `PMRD ... ac 0` comes at 53.594. So the first stall comes from the EC/firmware
(adapter-loss handling, `_Q06` SMI path, or the EC itself), not from any OS-side listener. A second stall is at
54.35-54.55 (a composite finished 201 ms late). That window includes the CoreMonitor GT-floor write (54.376); see
`../coremonitor/README.md`. Also note the system entered "Software Sleep" at 00:57:57.17, 3.6 s after the unplug.
Check that the reported 2-3 s of distortion is not partly the display going to sleep.

## Action
None for HPECWake. No kext, boot-arg or config change. The suspect is cleared.
