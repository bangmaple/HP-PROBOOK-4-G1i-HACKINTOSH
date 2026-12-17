# ecwake-periodic-20261216: ECWK dark wake every ~270 s on battery (staged, NOT installed)

HP ProBook 4 G1i 14, macOS 26.7.3, OpenCore, profile OCXE (acpi-split: firmware DSDT + SSDTs).
Nothing was written to `/Volumes/OCBOOT`. Source: `~/hackintosh/src/ecwake-periodic/`.

## Root cause

During the 16:15–16:31 battery lid-closed test the Mac slept, then dark-woke at 16:20:19, 16:25:20 and 16:30:14
(`time_slept` 266 s, 268 s, 248 s), each time "DarkWake from Deep Idle [CDN] : due to ECWK/".

**Proven** (logs in `evidence/`):

* The wake GPE is **0x6E, the EC SCI**. S0ixStandby: "Wake GPEs armed during halt = GPE 0x6e (EC), GPE 0x6f".
  HPECWake: `LastGpe6eFired = Yes`, sts 0x40 / en 0xc0.
* **GPE 0x23 does not wake the machine.** It is not armed during halt. No `_L23`/`_E23` exists in the DSDT or any
  of the 28 firmware SSDTs, and no `_PRW` uses 0x23. It is a tier-1 GPIO GPE (GPE0_DW1 bit 3). Its status bit
  latches whenever that GPIO toggles, even with its enable bit off, so S0ixStandby lists it alongside 0x6E. Which pad
  it is depends on GEI1 (GNVS), which is not readable offline. 1.2.0 records its sts/en bits at every wake (`LastWakeGpe23`).
* The **three "ACPI lid state changed: 0" lines** at each wake come from **HPECWake itself**. It sends a 0x80 message to
  LID three times, 150 ms apart, to re-read `_LID`. They are not EC lid events.
* The **8–40 s of awake time** is powerd's `InternalPreventSleep "PM configd - Wait for Device enumeration"`.
  It was held for 29 s, 39 s and 7 s, then "Maintenance Sleep" followed.
* The EC is already in its Modern Standby mode during sleep. S0ixStandby calls LPS0 `_DSM` fn 3
  → `PEPD` → `MSNT(1)` → `EC0.ECNT(1)` → EC `SLPT = 6`. The EC still raises SCIs in that mode, just as it does on Windows.

**Strong inference** (not byte-proven per wake, because 1.1.1 keeps only the last cycle's queries):

* The query is **`_Q09`**, battery status → `Notify(BAT0, 0x80)`. The EC raises it every time the charge drops by 1 %.
  * Battery: 4596 → 4432 mAh in 16.8 min, about 586 mAh/h (about 8 W, the known S0ix drain).
  * 1 % of 4606 mAh is 46 mAh, which takes about 4.7 min (~280 s). That matches the 248–268 s wake spacing.
  * The 98.5 / 97.5 / 96.5 % crossings fall at about 16:21, 16:25:45 and 16:30:30.
  * The overnight report found exactly one wake per 1 % step (151 wakes, `reports/Overnight sleep drain.md`).
* "100 %" in pmset is macOS rounding/HPBATFULL. The EC counts from its own full-charge capacity.
* There is nothing periodic in the EC beyond that. No thermal (`_Q05`), WMI or lid event is involved. The period is
  simply 1 % ÷ drain rate, so **the real fix for the rate is the S0ix drain** (PC10): at 0.5 W it is one wake per hour.

## Why not an SSDT / OC patch

* GPE 0x6E is the only EC wake path. Lid (`_Q0A`), power button (`_Q30`), AC (`_Q06`) and battery (`_Q09`) all share
  it, and `ECWK._PRW` (SSDT-HPECWAKE) has to arm it for lid-open wake.
* The SCI is raised by EC firmware before any AML runs. Renaming or wrapping `_Q09` cannot prevent the wake.
* The DSDT has no EC event-mask field. The only "sleep mode" knob is `SLPT`, already 6. Writing an S3 value to it while
  the platform stays in S0 is undocumented and risky.
* Dropping 0x6E from wake would break lid open, power button and AC wake.

So the response has to change on the macOS side. Linux does the same thing in its s2idle loop: it runs the EC query and
goes back to sleep unless a wakeup source fired. The `acpi.ec_no_wakeup=1` option goes further and disables EC wake
altogether. Windows Modern Standby runs `_Q09` and stays in DRIPS. macOS has no such loop. HPECWake already keeps these
wakes dark; 1.2.0 now ends them early. **No ACPI change, so there is nothing to compile with iasl or test with acpiexec.**

## Fix: HPECWake 1.2.0 (b2267f41)

The change is small and on top of 1.1.1. Diffs are in `src/*.diff`.

1. **Notification capture.** The driver registers general interest on the ACPI nubs BAT0, AC, LID, PWRB and HIDD, and
   records every `Notify` value. Its own LID nudge is filtered out.
2. **Re-sleep.** After an EC wake where the lid stays closed (the existing 3 checks), it waits for a `BAT0` notification
   plus 1.5 s, so the battery driver can read the new state. It then asks for sleep with
   `IOPMrootDomain::receivePowerNotification(kIOPMSleepNow)`. That is the same demand sleep powerd uses, and it still
   honours kernel CPU assertions. It does this only when **all** of the following hold:
   * no AC, LID, PWRB or HIDD notification since sleep, and no non-battery query drained;
   * `_LID` = 0;
   * dark wake (System Capabilities without Graphics);
   * `AC._PSR` = 0;
   * the battery is at or above **20 %**, read fresh from `BAT0._BST`/`_BIX`, not from the driver's cache.

   If any check fails it does nothing (old behaviour), and it gives up after 10 s without a BAT0 notification.
3. **Logging.** One kernel line per wake (`HPECWake: ecwake #N ... notify [BAT0 0x80 ...] ... -> reason / resleep`),
   plus ioreg `LastWakeNotifies`, `NotifyTotals`, `Resleeps`, `LastResleep` and `LastWakeGpe23`. Totals and the switch
   state are also in `debug.hpecwake.status`. This **proves the `_Q09` attribution** on the first test.
4. **Switches.**
   * `sudo sysctl debug.hpecwake.resleep=0` (log only) or `=1`, takes effect at once.
   * Boot-arg `-hpecnoresleep`.
   * Boot-arg `hpecwake_minpct=N` (5–100).

   The boot replay, drain and lid/power promotion from 1.1.1 are unchanged.

Build: `MAC_KERNEL_SDK=<MacKernelSDK> bash src/build.sh` with Apple clang 21.0.0. It is reproducible (b2267f41 twice).
The 1.1.1 source rebuilds to the installed 108eac75.

## Risks

* **Proven:** nothing on hardware yet. It compiles with `-Werror` and imports only public KPIs.
* Demand sleep can land while configd/network is still enumerating. That is the same as closing the lid during a dark
  wake. If a CPU assertion is held, the kernel cancels it ("cancel dark->sleep") and nothing is lost. The log shows that case.
* A power-button press with the lid closed, coming in the same wake as a battery step, keeps the machine awake through
  the PWRB/HIDD notification. If HP sends neither (OSYS/BTLD path), the 1.1.1 `_Q30` drain check still applies.
* Under 20 %, and on AC, behaviour is exactly 1.1.1. powerd and lowbatt-guard still see the low-battery wakes.
* This does not reduce the number of wakes, only their length (~30 s → ~3 s expected). Fewer wakes needs the PC10 fix.
* The path where HPECWake itself drains a `0x09` query at wake is untested. It is rare: the drain usually finds
  nothing, because AppleACPIEC has already taken the query.

## Install (OCXE first, one change per boot)

```
cd ~/hackintosh/usb/ecwake-periodic-20261216
bash install.sh --dry-run      # checks: SHA256SUMS, installed = 1.1.1 108eac75, Kernel->Add entry, ocvalidate
bash install.sh                # EFI/OCXE: backup to ~/hackintosh/backups/ecwake-periodic-OCXE-<ts>/, copy kext, ocvalidate
# reboot -> F9 -> "OpenCore XeGfx (HP)"; unplug AC; close the lid 20-30 min; open
bash verify.sh                 # within ~1 h
bash install.sh OC             # only after OCXE was tested
```

config.plist is not changed: same bundle and Kernel→Add entry.

## Verification

* `sysctl -n debug.hpecwake.status` should start `v1.2.0`, and ioreg `NotifyListeners` should read
  `BAT0 1 AC 1 LID 1 PWRB 1 HIDD 1`.
* In `verify.sh`, every battery wake shows `notify [BAT0 0x80 AC -0x00 LID -0x00 ...] ... -> LidClosed: stay dark / resleep`.
  That line is the proof that the query is `_Q09`.
* pmset shows `DarkWake ... ECWK` followed by `Sleep` a few seconds later, not after 8–40 s.
* These must still work:
  * lid open gives "Wake ... ECWK/Lid Open";
  * the power button with an external display wakes;
  * AC plug-in during sleep gives `stay: AC/...`;
  * below 20 % you see `stay: battery below minpct`.

## Rollback

* Instant, no reboot: `sudo sysctl debug.hpecwake.resleep=0`.
* One boot: add `-hpecnoresleep`.
* Files: `bash rollback.sh OCXE` (or `OC`) copies back 1.1.1 108eac75 from `rollback/`. The full backup made by
  install.sh is in `~/hackintosh/backups/ecwake-periodic-<profile>-<ts>/`.

## Side notes

* At each wake a `caffeinate` process (PIDs 1168, 2058, 2164; PreventUserIdleSystemSleep, 5–7 min) died. Something
  keeps starting `caffeinate` during tests. It does not block lid sleep, but it is worth finding.
* Files: `HPECWake.kext` (1.2.0), `src/` (source + build.sh + diffs), `rollback/HPECWake.kext` (1.1.1),
  `evidence/` (pmset, kernel and ioreg excerpts, no identifiers), `install.sh`, `rollback.sh`, `verify.sh`, `SHA256SUMS`.
