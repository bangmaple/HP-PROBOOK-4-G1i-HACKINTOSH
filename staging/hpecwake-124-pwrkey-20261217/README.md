# HPECWake 1.2.4: power key sleeps the Mac (2026-12-17)
Root cause (proven): a press runs EC0._Q30 -> PWPR -> Notify(PWRB, 0x80) (poll: EC23/VBDS bit 0 set for the 1.25 s hold).
AppleACPIButton (26.7.3, disassembled from the Boot KC) sends power-key down on that notify and then, every 10 ms, asks the
IOResources provider "IOPlatformPowerButtonState" (callPlatformFunction, UInt32 *state) whether the button is still down
(up to 601 ticks). With no provider it sends key up on the first tick: loginwindow saw down 21:27:23.823 / up .848 and logged
"power button released in:0.024872 which is less than the default:0.350000, IGNORING" (PBSleepsMachine:1).
Fix: HPECWake publishes that resource and answers with EC0.VBPS bit 0 (the EC's live power-button bit, what _Q30/_Q31 test).
- debug.hpecwake.buttons now starts with "pbs queries N down N errors N"; ioreg property PowerButtonStateProvider.
- Also contains the 1.2.3d1 readout (debug.hpecwake.buttons). Diff: HPECWake-1.2.3-to-1.2.4.diff. sha256 55d19869.
- Rollback: copy installed-backup-*/HPECWake-<P>.kext back.
