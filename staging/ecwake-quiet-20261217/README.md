# ecwake-quiet-20261217: stop the 1 %-battery ECWK dark wakes (45 s each) without losing lid/power/AC wake

Staged, NOT installed. OCXE only. Make one change per boot.
Contents: `HPECWake.kext` 1.2.3 (binary sha256 `47fd4aa940002a66f19857b135b08f4e021bd89bd5a84de99651b2dbb936c667`,
two identical builds; source `src/`, diff vs 1.2.1 `src/HPECWake-1.2.1-to-1.2.3.diff`), `install.sh`, `rollback.sh`,
`dw-report.sh`, `tests/`, `evidence/`.

## The problem (proven, `evidence/darkwake-0119.txt`)
- The HP EC raises query `_Q09` (battery status) at every 1 % step, also while asleep. GPE 0x6E wakes the machine
  from Deep Idle. On battery that is a wake every ~6 min; on AC while charging, every ~50 s.
- powerd then holds a CPU assertion, "PM configd - Wait for Device enumeration", for exactly 45 s. It refuses every
  kernel sleep request in that time (`System sleep prevented by kPMCPUAssertion` / `cancel dark->sleep`), so
  HPECWake's resleep cannot take effect.
- GPE 0x6E cannot simply be masked: the lid (`_Q0A`), the power button query (`_Q30`) and AC (`_Q06`) use the same
  EC GPE.

## Fixes, ranked by safety

### 1. RECOMMENDED: S0ixStandby's EC filter, the Linux s2idle behaviour (`zsh install.sh ecfilter on`)
- **What it is.** The installed S0ixStandby (a69c53c7) already contains it, off by default. Boot-args only:
  `-s0ixecfilter s0ixecignore=09`.
- **How it works.** In its IOPlatformActiveAction it runs on the boot CPU with interrupts off, before macOS reads
  the wake status. If only the EC GPE ended the halt, it reads the EC queries (QR_EC 0x84).
  - If every query is on the ignore list (here only `09`, battery), it clears the GPE status, takes the pending SCI
    through a one-vector EOI-only IDT copy, and re-enters MWAIT C10. **No system wake, no dark wake, no powerd.**
  - Anything else leaves the loop and wakes normally: lid open `0A`, power `30`, AC `06`, PWRBTN/RTC status, another
    GPE or another interrupt vector. This is the same design as Linux's `acpi_s2idle_wake` / `acpi_ec_dispatch_gpe`
    loop.
  - The swallowed `_Q09` runs once, 300 ms after the next real wake, so battery state is current. Its source is
    `~/hackintosh/src/kext-audit/S0ixStandby/S0ixStandby/S0ixEcFilter.cpp` (after vikenzo196/S0ixSleep, BSD-3).
- **Why `09`.** HPECWake shows `LastWakeQueries 0x09` on every battery wake.
- **Ordering with HPECWake.** Wake/active platform actions run in reverse priority. S0ixStandby (0x8000) runs
  before HPECWake (20000), so HPECWake only sees the wakes that really happen.
- **Check it** (after a lid-closed battery period): `ioreg -rc S0ixStandby -d1 | grep -A20 "EC filter"` should show
  `on (-s0ixecfilter)`, `ignored wakes` counting up, and an `EC filter log`. pmset should show no more
  `DarkWake ... ECWK` per 1 %.
- **Risk.**
  - Low-level code (IDT copy, TPR, MWAIT with IF=0). It is opt-in and upstream, but has not yet run on this machine.
  - Battery events no longer wake the Mac while it sleeps. powerd's own RTC low-battery check wakes still work (RTC
    exits the loop). hibernatemode 0 means macOS would not have acted on a low battery in sleep anyway; see the staged
    lowbatt-guard.
- **Kill.** `zsh install.sh ecfilter off`, or delete the two args in the OpenCore picker.

### 2. OPTIONAL: battery trip point `_BTP` (`zsh install.sh kext`, reboot, then `zsh install.sh btp 5`)
- **AML** (`evidence/aml-btp.txt`):
  - `BAT0._BTP(mWh)` calls `EC0.BTTP`, which writes `BRC = mWh * 1000 / BDV` (mAh). Writing the EC's
    remaining-capacity register sets the alarm. This is the call Windows' battery driver makes.
  - macOS and SMCBatteryManager never call `_BTP` (grep: no use), so the EC runs with no trip programmed.
- **Offline** (`tests/results-btp.txt`, acpiexec on the firmware tables):
  - `_BTP(40000)` sets BRC = 3448, a repeat is skipped, and `_BTP(0)` sets BRC = 0.
  - In the macOS model without ECEnabler the 16-bit BRC write fails cleanly. The real machine has ECEnabler loaded,
    so it should succeed there.
- **What 1.2.3 does** (opt-in `hpecbtp=N`, 1..50): at `kIOMessageSystemWillSleep`, on battery only, it sets
  `_BTP(remaining - N % of full)`, never below 5 % of full. On every wake (`HasPoweredOn`) and in stop() it sets
  `_BTP(0)`. Status line: `btp N% active … sets … errors … rc`.
- **Unknown.** Whether this EC stops the per-1 % `_Q09` when a trip is set. Measure HPECWake `Cycles` per hour with
  and without it.
- **Where it matters.** Only without fix 1, or to also cut the EC/SCI work inside the halt.
- **Risk.** Low: HP's own method, cleared on wake. Not a wake-source change.

### 3. The 45 s itself (root cause, in progress): HPECWake 1.2.2+ recorder
- **Expected cause** (inferred, not yet proven). powerd waits for the IOKit registry to go quiet (its binary has
  `IOBusyInterest` and `iokitwaitquiet-spindump.txt`), and some service stays busy past 45 s after every dark wake.
- **Recorder.** 1.2.3 still records leaf busy services at +2/+8/+20/+40 s of each dark wake (`LastDarkWakeBusy`,
  `debug.hpecwake.status`, live `sysctl debug.hpecwake.busy`). Run `dw-report.sh` after a battery lid-closed period
  to name it, then fix that driver.
- **Not done: a "time-limited override" of powerd's assertion.** Releasing it from the kernel needs the private,
  non-KPI `IOPMrootDomain::setPMAssertionUserLevels`, which is not in MacKernelSDK's RootDomain.h. It would also
  override powerd's state machine for every user assertion. With fix 1 the BAT0-only dark wakes no longer happen, so
  a scoped override has nothing left to target. The remaining real wakes (lid, AC, RTC maintenance) are not changed.
- **Kill switch.** `-hpecnobusy`.

## Suggested order
1. `zsh install.sh ecfilter on`, then reboot. Battery lid-closed for 30 min, then `zsh dw-report.sh` and the
   S0ixStandby `EC filter` properties.
2. Only if fix 1 is not enough or is undesired: `zsh install.sh kext`, reboot, `zsh install.sh btp 5`, reboot, then
   test the same way.
3. The 1.2.3 recorder (installed in step 2) names the 45 s culprit at the next dark wake that does still happen
   (lid/AC/maintenance).

Rollback: `zsh rollback.sh`, which turns both args off and restores the HPECWake backed up by install.sh.

Not verified: none of this has run on hardware. The filter's behaviour on this EC is unverified (the log will show
it), and so is the EC's response to `_BTP`.
