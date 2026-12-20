# fan-curve-20261219: HP "Performance" EC fan table under load (HP ProBook 4 G1i, Core Ultra 7 255H)

**Status: staged, NOT installed.** Nothing was written to OCBOOT, config.plist, NVRAM or the EC. No sudo, pmset or reboot.
Deliverable: SMCHPSensors **1.2.0** (`790d4e26`, two identical builds) + **SSDT-HPFANTBL** (`04fda34a`), OCXE only.

## 1. Measured baseline (read-only, 12-19 23:24, `evidence/baseline-load-20261219-2324/`)
Test: `run_load.sh` (16 threads, 75 s). Fan read from the SMCHPSensors status and SMCSuperIO, every 2 s.
- The fan stays at **2825 rpm** for the first ~40 s while the package climbs 66 -> 92 C. The EC target FTGC does not move.
- After that it ramps slowly, about one count every 4-10 s: 2926 (89 C), 3192 (93-99 C), 3413 (97 C), 3668, then
  **3781-3840 rpm** at **101-105 C**. That is 81-85 % of max (GFSD). Max is about 4504 rpm (GFSD estimate; 4556 in 1.1.2).
- The package hits TjMax 105 C (TjMax 105, TCC offset 1). `LIMIT_REASONS` 0x11001100. The load ran at P 4091 / E 3692 /
  LP-E 1795 MHz median per cluster.
- So the EC curve is slow and does not reach max even at TjMax. Cooling headroom is about 700 rpm (about +18 %
  airflow) and about 40 s of earlier ramp.

## 2. How the fan is decided on this machine (proven)
- **The EC runs its own closed loop.** FTGC (EC 0x2F) is the EC's live target, and the EC rewrites it.
- **Host target writes are refused.** fan-max 1.1.2 on hardware: the STMM 0x30 write was ignored and read back the
  EC's own value. The WMPV/SMI path failed with rc 0xe00002bc. Not retried.
- **Windows selects which EC curve runs.** Intel DTT writes `EC0.AFAN` (EC 0x2D) through `\_SB.IETM.IMOK` -> `PNVN`/`PNVO`
  (ssdt20 4805-5098). For PNVN the value is `AFAN = FANS` (3 bits).
- **No DTT on macOS, so AFAN is never written.** The EC stays on whatever table it booted with.
- **HP's own policy data (new).** The DTT data vault in the firmware (ssdt20 `GDDV`, 7 SKU variants, LZMA) was decoded
  with `tools/gddv_extract.py` and `tools/np.py`. Full list: `evidence/gddv-notifyplatform.txt`. The APAT "NotifyPlatform" OEM
  values use **only FANS = 0 and FANS = 1**:
  - **FANS = 1** in `H28_UMA_AC_Performance` (0x00080009: PSPS 1 = Performance, H-series 28 W UMA = this CPU).
    Its APCT conditions include AC, an adapter-watts condition >= 0x41 = 65, and an OEM condition == 100. The reading
    "Best performance slider" is an interpretation.
  - **FANS = 1** in `H28_UMA_Safety mode` (0x0048000a), which also caps PL1 to 10 W. Its trigger is SEN6 = "Extra Skin
    Sensor 2" (`\_TZ.SK1Z`) > 3452 dK (72 C).
  - FANS = 0 in every normal AC/DC policy.
  - So table 1 is HP's hotter-condition / performance fan table.
  - On macOS, without DTT, even the skin-temperature safety switch to table 1 never happens.
- **The HP WMI thermal-mode command does not touch the EC.** `WMIV.SHDM` (HP thermal mode) only stores HGDM/ODVE and
  notifies DTT. Without DTT it has no effect on the fan.
- **No other fan path in the AML.** There are no `_ACx` fan devices for macOS. `KFCL/KSFS` (MFAC/CFAN) have no callers.
  STMM 0x20-0x24 writes the zone temperatures CRZN/TEMP (a test override). **Rejected:** feeding the EC a fake
  temperature can hide a real one, which weakens EC protection.
- **No BIOS option.** "Fan Always On while on AC" only stops the fan from stopping; it does not change the curve.

## 3. Design (best supported, smallest)
- **SSDT-HPFANTBL** adds `\_SB.WMIV.XFTB(Arg0)`:
  - Darwin-gated, and only when `EC0.ECRG` = 1. Takes the firmware's `EC0.ECMX` mutex, so access goes through
    AppleACPIEC with no raw port I/O.
  - Arg0 0 or 1 writes AFAN = Arg0 (the whole byte, exactly as PNVN writes it). Any other Arg0 only reads.
  - Returns AFAN, or 0x100 when there is no access.
  - Off macOS it does nothing.
- **SMCHPSensors 1.2.0** reuses the existing fan module: its workloop, 2 s timer, package temperature from MSR 0x1B1,
  sleep/shutdown hooks and status sysctl. Patch: `src/SMCHPSensors-1.1.3-to-1.2.0.patch`.
  - **Mode 7 `table`:** AFAN = 1 when pkg >= 85 C for 2 samples (about 4 s). AFAN = 0 after 3 samples <= 75 C and at least
    30 s on. Boot-args `smchpfantblon/off/min` exist, but boot-args are at 1009/1023 bytes, so the defaults are built in.
  - **Mode 8 `table-on`:** AFAN = 1 always (= HP Performance mode). Use it for the A/B test, or as a "quiet off" toggle.
  - The FTGC target path stays EC auto in modes 7/8. No FTGC writes.
- **A user agent (hpfnkeysd/micledd pattern) is not used.** Userland cannot evaluate ACPI, and the kext already has
  the loop and the sleep hooks.

### Safety: how control returns to the EC
The EC always stays in closed-loop control. We only pick which of HP's two curves it runs, with HP's own values. TCC,
PROCHOT, TjMax and the EC critical shutdown are untouched. This only adds cooling.
- **Every write is read back.** If table 1 is not accepted, the table modes turn off for the boot and table 0 is
  written back.
- **If the EC changes AFAN while we hold a value:** re-assert twice, then fault and write table 0.
- **Table 0 is written back on:** leaving 7/8, `debug.hpfan.mode=0` / `hpfan ec` (also clears a table-1 leftover from
  a crashed boot), `kIOMessageSystemWillSleep`, WillPowerOff/WillRestart, and kext `stop()`.
- **After wake:** the hysteresis resets and polling resumes 10 s after HasPoweredOn.
- **Monitor mode (1) never writes.** At start it only reads AFAN once.
- **Start gate:** XFTB must exist and the boot AFAN must be 0 or 1. Any other value disables 7/8 (unknown BIOS meaning;
  `-smchpfanforce` overrides).
- **A boot AFAN of 1** (warm reboot after a crash) is put back to 0 by the first tick in mode 7/8.

### Failure modes
- **Kernel panic or hang while AFAN = 1:** the fan stays on the Performance table (louder, never hotter) until the
  next boot runs mode 0/7/8 or the EC resets. It is unknown whether a warm reboot clears AFAN; the status shows `boot 0x..`.
- **The EC ignores AFAN (accepts the byte, same curve):** no harm and no gain. The A/B test shows it (rpm curve unchanged).
- **SSDT missing:** status shows `XFTB missing ...`, and 7/8 do nothing.
- **acpiexec on macOS:** not applicable. The AML was tested offline only (section 5).

## 4. Expected effect (SPECULATIVE until the A/B test)
- **Fan:** the table-1 curve is not visible in the AML (it lives in EC firmware).
  - If it behaves like other HP performance tables: an earlier and higher ramp, toward ~4500 rpm under sustained load,
    instead of 2825 for 40 s and then 3800.
- **Temperature and clocks:** the CPU is power/thermal bound at TjMax (PL1 1024 W, thermal-limited).
  - +18 % airflow typically buys 3-6 C at the same power, or about +100-200 MHz all-core at TjMax.
  - The first ~40 s of a burst benefit most.
- **Noise:** louder under load. Mode 7 returns to table 0 below 75 C, so idle and light-load noise are unchanged.
  Mode 8 may also raise idle rpm.

## 5. Proven offline
- **AML:** iasl 20160930 (battery-info build) and iasl 2026 compile it with 0 errors, 0 warnings.
- **acpiexec** (`tests/run_fantbl.py`, `tests/results-fantbl.txt`) on the acpi-split live OCXE model (ACPICA 20160930 +
  Darwin + AppleACPIEC 8-bit) and on the pristine firmware set (ACPICA 2026, no Darwin):
  - Darwin with ECRG 1: XFTB(0xFF) = 0, XFTB(1) sets AFAN 1, XFTB(7) is refused (read only), XFTB(0) restores 0.
  - FTGC, FRDC and CRZN are untouched.
  - With ECRG 0, or without Darwin: no access (0x100), AFAN unchanged.
  - 0 ACPI errors. **PASS.**
- **Kext:**
  - My source copy rebuilds 1.1.3 bit-identical to the installed `0731befc` first.
  - 1.2.0 builds reproducibly (`790d4e26` twice).
  - No new imports beyond 1.1.3's KPIs. No mp_rendezvous/mp_cpus_call, no MSR writes.
  - Host self-check of the new hysteresis: `tests/hyst_test.sh` -> `fanHyst OK`.
- **Installer:** install -> bootarg 7 -> uninstall, dry-run on a scratch copy of the OCXE EFI (`EFI=<copy>`). ocvalidate
  is clean at each step. The config is byte-for-byte equal to the live one after uninstall.
- **Not proven:** that the EC keeps AFAN, and that table 1 is a louder/faster curve. Only the hardware test answers this.

## 6. Install (user; OCXE; one change per boot)
```
cd ~/hackintosh/usb/fan-curve-20261219
zsh install.sh status
zsh install.sh install        # boot A: kext 1.2.0 + SSDT-HPFANTBL; smchpfan=1 stays (monitor: reads AFAN once, no writes)
zsh install.sh cli            # optional: hpfan 1.2.0 (adds 'hpfan table' / 'hpfan perf')
```
**After boot A (no reboot needed for the test):**
1. Read the start state: `sysctl -n debug.hpfan.status | tr '|' '\n' | tail -1`. Expect `table 0 (AFAN 0x00, boot 0x..) ... table ok`.
2. Run the A/B test. Wait until the fan is back at idle rpm first, then:
   ```
   sudo sysctl debug.hpfan.mode=8         # EC table 1 (HP Performance)
   (while sleep 2; do echo "$(date +%T) $(sysctl -n debug.hpfan.status | cut -d'|' -f4-6)"; done) > /tmp/fan-t1.txt &
   OUT=/tmp zsh ~/hackintosh/usb/cpu-freq/pl-tools/run_load.sh; kill %1
   sudo sysctl debug.hpfan.mode=1         # back to monitor = table 0 written back
   ```
3. Judge the result:
   - **Pass:** FRDC rpm rises earlier and higher than the baseline (2825 rpm for 40 s, then about 3800).
   - **Pass:** `tail -5 /tmp/load_cf.txt` shows higher P/E MHz than 4091/3692.
   - **No effect:** same rpm curve. Then AFAN is not honoured: run `zsh uninstall.sh`.
   - **Fault** in the status: control was handed back automatically.

**Boot B (only if the A/B test passed):** `zsh install.sh bootarg 7` (same length as smchpfan=1, stays at 1009 bytes).
Mode 7 then runs from boot.

## 7. Verify / rollback
- **Verify:** `hpfan watch` shows `table 1 ... HOT` under load and `table 0` about 30 s after the load ends.
  Sleep/wake: the log shows `fan table 0 set (sleep)`:
  `log show --last 1h --predicate 'eventMessage CONTAINS "SMCHPSensors fan"'`.
- **Instant rollback:** `sudo sysctl debug.hpfan.mode=1` (or `hpfan ec`), which writes table 0.
- **One boot:** `-smchpfanoff` in the picker, which starts no fan module (AFAN is not written).
- **Full rollback:**
  1. Run `sudo sysctl debug.hpfan.mode=0` first, while 1.2.0 is still loaded.
  2. Then `zsh uninstall.sh`. It restores the backed-up 1.1.3 kext, removes the SSDT and its ACPI/Add entry, and sets
     smchpfan 7/8 back to 1.

## 8. If AFAN turns out not to work: what is left
Every remaining lever needs something not proven safe, so nothing else is staged:
- **SMM/WMI fan commands:** not in the ASL. The probe in 1.1.3 failed (rc 0xe00002bc).
- **Faking EC zone temperatures (STMM 0x20-0x24 / CRZN-TEMP):** rejected. It weakens EC protection.
- **Running full IMOK:** rejected. It also changes PL1 limits, ODVP and the GPU mode bits.
- **What remains:** less heat for the same work, using the existing PL/EPP levers (HWPFix boot-args, xegfx-hp-tune EPP).

## Files
`smc/SMCHPSensors.kext` (1.2.0) · `acpi/SSDT-HPFANTBL.{dsl,aml}` · `src/` (SMCHPSensors.cpp, SMCHPFan.inc,
Info.plist, 1.1.3->1.2.0 patch, build.sh; editable copy in `~/hackintosh/src/fan-curve/`) · `hpfan` ·
`install.sh` `uninstall.sh` · `tests/` (run_fantbl.py + results, hyst_test.sh) · `tools/` (GDDV extract/decode) ·
`evidence/` (baseline load, GDDV NotifyPlatform table) · `SHA256SUMS`.
Build: `SRC=~/hackintosh/src/fan-curve/SMCHPSensors OUTDIR=<dir> bash src/build.sh` (pins: VirtualSMC SDK ebea726 fork,
Lilu 1.7.3 headers, MacKernelSDK 3f75008, Apple clang 2100.1.1.101).
Not found: the user remark "i tried but seems the fan still there" (grep of notes/READMEs found no such line).
