# ACPI review + idle-power set, 2026-12-15 (staged, NOT installed)

HP ProBook 4 G1i 14 / Core Ultra 7 255H / OpenCore 1.0.8 / macOS 26.7.3.
Everything here was built and checked offline. Nothing was written to
`/Volumes/OCBOOT`; the installer has never been run against the real EFI.

## Short version

* The ACPI set is in good shape. No broken SSDT and no wrong scope. Darwin
  gating is correct everywhere, and nothing points at a missing path.
  EFI/OC and EFI/OCXE carry identical ACPI files (same sha256) and identical
  ACPI / DeviceProperties sections.
* Problems found are small: two dead SSDTs (MCHC, SBUS), two firmware errors
  in every boot log (PLT_RTD3 RP01/RP06), and two OC patches that are now
  no-ops. None of them costs measurable power.
* **ACPI is not what holds the package at PC2.**
  * Device interrupts are low: < 1000/s in total (CNVi ~400/s, NVMe ~300/s,
    GFX0 69/s, EC0 5/s, XHCI 3/s; `tools/iorirq`). There is no GPE/SCI or
    GPIO storm.
  * The idle cores already sit in core C6 for ~100 % of the time.
* **Biggest lever found: the CPUID spoof (X1, opt-in).**
  * `Kernel->Emulate Cpuid1Data` is Comet Lake `55060A00` on OC and OCXE.
    It was switched back from Ice Lake during the 12-14 freeze bisect, and
    the 4th freeze then happened with Comet Lake, so CPUID was ruled out.
  * XCPM takes its idle states (MWAIT hints) from the spoofed CPU's table.
    S0ixStandby `docs/SETUP.md` gives the Deep Idle results:
    * Raptor Lake-U and Raptor Lake-H with Comet Lake: "core stops at C6
      (CC7 0 %), package PC2 99 %".
    * The same machines with Ice Lake `0x706E5`: CC7 99 % / PC10 99 %.
    * The project's own `scripts/apply_sleep.py` says it too: "the Comet Lake
      spoof caps the package at PC2".
  * The pattern measured here when awake matches: cores in C6 only, the
    package at PC2 only, PC3/6/8/10 = 0.
  * It is staged as **X1** (the same value `apply_sleep.py` sets). It is
    **not** in the `acpi` group, because it also changes the XCPM P-state
    table the CPU-frequency work is tuned on (ctra2 / HWPFix). Coordinate,
    and install it alone.
* **Other awake blockers (not ACPI):**
  1. some core is in C0 ~50 % of the time at "idle" (kernel_task at ~70 % CPU in every
     sample). Find the thread with `sudo powermetrics
     --samplers tasks` / `sudo spindump`;
  2. the display engine runs without DMC / DC states (the XeGfx work);
  3. PCIe ASPM. The Realtek driver forces ASPM off on the LAN link
     (`pci-aspm-default = 0` on RP05 and the NIC). The NVMe link has no
     `pci-aspm-default` (C4, C5).
* **Lid sleep (Deep Idle)**: the ACPI side is complete (LPS0/LXEN, PEPD
  `_DSM`, ECWK `_PRW 0x6E`). What is left is X1 plus the S0ixStandby
  boot-args S1-S5.
  * If the package stays at PC2/PC3 after a sleep even with X1: S0ixStandby
    PLATFORMS.md says the `_DSM` fn 5 Type-C IOM DPOF bit holds ADL/RPL at
    PC2/PC3. Try `s0ixfn=0x198` from a fresh boot (not staged; this machine
    has TCSS with the TBT functions off).

## 1. Inventory (EFI/OC = EFI/OCXE)

| Item | What it does | Needed here? | Correct? / notes |
|---|---|---|---|
| DSDT.aml | HP DSDT with 34 constant module-level `If` → `Scope`, `_OSI`→`XOSI`, CNVW `_STA`, RTC IO len 2 | yes (ACPICA 2016 otherwise drops the DSDT) | OK. 0 errors in acpiexec 2016 |
| APIC.aml (+ Delete APIC) | x2APIC MADT → Local APIC: 16 enabled + 32 disabled entries | yes | OK. ProcessorIds 0-47 match C000-C02F |
| SSDT-PLUG-ALT | 48 `Processor` objects C000-C02F (firmware has only `Device` PR00-PR47), plugin-type=1 on C000 | yes (XCPM needs Processor objects) | OK. The 32 extra objects show "Disabled" in the log, which is cosmetic |
| SSDT-EC | fake `EC` (ACID0001) for AppleBusPowerController | yes (real EC is EC0) | OK |
| SSDT-USBX | 3000 mA sleep/wake port limits | yes | OK (TXHC shows kUSBSleepPortCurrentLimit=3000) |
| SSDT-RTCAWAC | root `\_INI` sets STAS=1 under Darwin (RTC on, AWAC off) | yes | OK (RTC device present, AWAC absent) |
| SSDT-XOSI | `XOSI` answers up to "Windows 2017" under Darwin | yes | OK. Covers every Windows string the DSDT's OS detection checks |
| SSDT-PNLF | PNLF under GFX0 | keep | OK (registered/matched) |
| SSDT-ALS0 | fake ALS for SMCLightSensor | keep | OK |
| SSDT-SBUS | BUS0 (`smbus`) under SBUS | **no effect** | AppleSMBusPCI is loaded but doesn't attach to 8086:7722; BUS0 is `!registered !matched`. Cleanup → C1 |
| SSDT-MCHC | MCHC `_ADR 0` under PC00 | **no effect / duplicate** | the DSDT already has `Device (MC)` `_ADR 0`, which owns 0:0:0 (`acpi-path …/MC@0`). MCHC is an orphan (`!registered`). Cleanup → C1 |
| SSDT-PC02-OFF | Darwin `_STA=0` on secondary host bridge PC02 | keep | OK (PC02 has no `_STA` in DSDT; absent from IODeviceTree) |
| SSDT-DEEPIDLE | `\_SB.LPS0`, `\_GPE.LXEN` = 1 under Darwin | yes (S0ixStandby) | OK. `IOPMDeepIdleSupported = Yes` |
| SSDT-HPECWAKE | proxy ECWK (HPEC0001), `_PRW {0x6E, 3}` under Darwin | yes (HPECWake, lid wake verified 12-14 18:02) | OK |
| SSDT-LIDWAKE | `_PRW 0x6E` on `\_SB.LID` | **disabled in config, keep it disabled** | It would make every EC event a "lid" wake again (the 16:08 spurious wake). Don't re-enable it together with HPECWAKE |
| Patch `_OSI`→`XOSI` (all tables) | | no-op now | matches only the firmware DSDT, which DSDT.aml replaces (no firmware SSDT uses `_OSI`). A harmless fallback if DSDT.aml is ever disabled. Patches don't reach added tables, which is why the `_OSI("Darwin")` gates work |
| Patch CNVW `_STA`→Ones | | no-op now | same: only in the firmware DSDT (2 hits), already baked into DSDT.aml |
| Delete DMAR (disabled) | | n/a | `DisableIoMapper=true` covers it |
| Quirks | all off except ResetLogoStatus | OK | |

PEPD (`INT33A1`, `_CID PNP0D80`, `_STA` = 0x0F via S0ID=1) has
`_DSM` Intel fn0 = 0x7F (fns 1-6) and Microsoft fn0 = 0x0181 (fns 7, 8).
S0ixStandby reads exactly these masks (127 / 385). FADT has
LOW_POWER_S0_IDLE, LPIT is OK (SLP_S0 counter 0xFE00193C @ 8197 Hz), and
sleep states are S0 S4 S5.

## 2. Boot-log ACPI messages (boot 2026-12-15 00:12; every line is logged twice)

| Message | Cause | Action |
|---|---|---|
| `AE_BAD_PARAMETER Could not install PciConfig handler for Root Bridge PC00` | Apple's ACPICA build, seen on every hackintosh | none |
| `\_GPE: Missing expected return value` / `Expected return object of type Integer` | something evaluates the `\_GPE` scope object as the predefined `_GPE` name during init; logged before SSDT-DEEPIDLE/HPECWAKE existed (HP-NOTES 12-14) | none (harmless) |
| `Invalid type (Method) for target of Scope operator [RP01]` + `Method parse/execution failed [\_SB.PC00.RP01] AE_AML_OPERAND_TYPE`, the same for RP06 | firmware PLT_RTD3 SSDT: `Scope(RPxx){ If (RD3S == One) { Scope(\_SB.PC00.RPxx) … } }`. ACPICA 2016 runs the deferred `If` with RPxx temporarily typed as Method, so the inner Scope fails. RD3S=1 only on RP01 (0:1c.4) and RP06 (0:1c.5), both function-disabled (not on PCI). Reproduced in acpiexec 20160930 (`tests/run_acpiexec.sh forced`) | **C2** |
| `EC OBF=1 poll timed out` (AppleACPIEC, 3x in 25 min, at runtime) | hypothesis: SMCSuperIO's generic EC fan reader (`ec-device`/fan props on 1f,0) talks to the EC outside AppleACPIEC's locking. SMCSuperIO logged nothing this boot, so this is unconfirmed | not staged. Test: remove the `ec-device`/`fan*` props from `PciRoot(0x0)/Pci(0x1f,0x0)` for one boot (loses fan RPM) and see whether the timeouts stop |
| `AppleNVMe Assert failed: ( 0 != data )` (IONVMeFamily, at boot) | pre-existing, before any change here | baseline: watch that C4 doesn't add timeouts/resets |

## 3. PCI functions without a driver: decisions

| BDF | ID | ACPI | Function | State now | Decision |
|---|---|---|---|---|---|
| 00:04.0 | 8086:7d03 | TCPU | DTT / processor thermal | D3 (firmware) | leave (already off) |
| 00:08.0 | 8086:774c | GNA0 | GNA | D3 (firmware) | leave (already off; S0ixStandby -s0ixd3 keeps it for sleep) |
| 00:0b.0 | 8086:7d1d | VPU0 | NPU | D3 (firmware) | leave (same) |
| 00:0a.0 | 8086:7d0d | – | PMT/telemetry (VSEC) | unknown | leave (no ACPI node; S0ixStandby D3s it for sleep) |
| 00:1e.0 | 8086:7725 | UA00 | LPSS UART0 | D0 assumed (no driver; D0 will show it) | **C3: D3hot at boot** (unused; BT is USB) |
| 00:1e.2 | 8086:7727 | SPI0 | LPSS GSPI0 | D0 assumed | **C3: D3hot at boot** (unused; fingerprint is USB) |
| 00:16.0 | 8086:7770 | HECI | CSME HECI | D0 | leave. CSME/PTT interface; little to gain awake. S0ixStandby D3s it for sleep. S3 = PTT idle |
| 00:14.2 | 8086:777f | – | PCH shared SRAM | D0 | leave (PMC uses it) |
| 00:1f.5 | 8086:7723 | – | SPI flash controller | D0 | leave (BIOS/SMM NVRAM) |
| 00:1f.4 | 8086:7722 | SBUS | SMBus | D0 | leave (no driver attaches; C1 only drops the fake BUS0) |
| 00:00.0 | 8086:7d06 | MC | host bridge | – | leave |

Hardware that is not there at all (BIOS function-disabled, nothing to do):
ISH, THC0/1, IPU, XDCI, HEC3, I2C2-5, I3C0, UART1/2, GSPI1/2, SATA, all PCH
root ports except RP05 (LAN) and RP09 (NVMe), the TCSS TBT DMA/root ports
(TDM0/1, TRP0-3), SD, WWAN.

Never touched: GFX0, CNVi Wi-Fi (00:14.3), BT/camera/fingerprint (USB), NVMe,
XHCI + TXHC (both carry ports in the map), I2C0/I2C1 + GPI0 (touchpad /
touchscreen), EC0, PS2K, BAT0/AC/LID/PWRB, HDAS, PNLF, LAN (en0 = built-in /
iServices).

## 4. Changes, ranked (each one separable; test one per reboot)

Install order suggestion: **D0 → C2+C1 → C3 → C4 → X1 (coordinated, alone) → S1 → C5 → S2…S5**

| ID | Change | Kind | Benefit | Risk | Proven? |
|---|---|---|---|---|---|
| D0 | boot-arg `-s0ixpcidump` | NVRAM | diagnostic only: S0ixStandby lists LnkCtl ASPM/CLKREQ, LTR, L1SS and the power state of every PCI function, awake and at sleep. This is the data needed to judge C3/C4/C5/S1 | none (read-only) | documented S0ixStandby feature |
| C2 | 2 ACPI patches on PLT_RTD3 (`If (RD3S == One)` → `== Ones` for RP01/RP06 only; OemTableId + TableLength 0x275C9 pinned, Count 1) | ACPI | removes all 4 RP01/RP06 errors (cosmetic) | very low: only skips code that fails today, for two ports that don't exist on PCI; inert after a BIOS update (length pin) | mechanism reproduced in acpiexec 2016; patched table disassembles with exactly 2 changed lines |
| C1 | disable SSDT-MCHC + SSDT-SBUS | ACPI | cleanup; drops the duplicate `_ADR 0` node | very low (both are unbound) | verified unbound in ioreg (Dortania: SSDT-MCHC is for boards with no `_ADR 0` device) |
| C3 | SSDT-LPSSD3: UART0 + GSPI0 → D3hot at boot via firmware `SOD3(…, 1, 0)` (PMCSR only, BAR0 kept), Darwin + PCI-mode gated | ACPI | small, speculative: 2 driverless LPSS IPs off while awake. Lasts until the first sleep (then S0ixStandby `-s0ixd3` handles them) | low (nothing uses them) | acpiexec 2016: no errors, PMCSR → 3, BAR0 unchanged |
| C4 | `pci-aspm-default = <02000000>` (L1) on RP09 `PciRoot(0x0)/Pci(0x6,0x0)` and the SSD `…/Pci(0x0,0x0)` | DeviceProperties | potentially the largest awake gain among the ACPI/PCI changes: an NVMe link that never enters L1 is a known PC8+ blocker. Both ends advertise L1 (SSD LnkCap ASPM=L1, exit 2-4 µs; RP 32-64 µs) | **medium**: it's the boot disk. Some WD/SanDisk drives misbehave with ASPM; worst case is I/O timeouts. Fallback: boot OCGOP/OCSAFE (untouched) and roll back | NVMeFix's documented method (alternative: boot-arg `-nvmefaspm`); not tested on SN5000S |
| X1 | `Cpuid1Data` `55060A00` → `E5060700` (mask unchanged `FFFFFFFF…`) | Kernel | **the biggest one for package depth**: documented as the difference between PC2 99 % and PC10 99 % in Deep Idle on RPL-U/H. Probably also lets awake idle go below PC2 | low-medium: this machine booted with it 12-14 (CPUID was cleared in the freeze bisect). It changes XCPM's P-state table too, so the CPU-frequency tuning (ctra2, HWPFix) must be re-checked; install alone | documented in S0ixStandby SETUP.md (RPL-H, 3 reports); not measured on ARL |
| S1 | `-s0ixl12 -s0ixclkpm` | NVRAM | sleep only: NVMe link L1.2 + CLKREQ for the Deep Idle halt (S0ixStandby: an RPL-H NVMe went PC3 → PC10, ~1.5 → 0.3 W package) | medium: link changes at sleep, restored at wake | reported on RPL-H / ADL; not on ARL |
| C5 | RealtekRTL8111 `disableASPM` true → false (kext Info.plist) | kext | lets the LAN link use ASPM; today the driver forces `pci-aspm-default = 0` on RP05 + NIC, so the link never sleeps even with no cable | **medium**: the driver's own warning; some RTL8168 revisions drop the link / stall TX with ASPM. en0 is active (1000baseT) | Linux r8169 enables L1 on 8168h for PC10; not tested here |
| S2 | `-s0ixlpssd3` | NVRAM | sleep only: I2C0/I2C1 (VoodooI2C) LPSS D3hot for the halt (`LPSS_PG_STS`) | low-medium: touchpad after wake (S0ixStandby saves/restores LPSS private regs; fine on ThinkPad E16) | reported |
| S3 | `-s0ixtpmidle` | NVRAM | sleep: PTT goIdle + locality release once (CSE power-gating) | low | reported (#22) |
| S4 | `-s0ixhdapm` | NVRAM | sleep: HDA clock gating, ~0.4-0.6 W on X1Y7 | low-medium: audio after wake (VoodooHDA + ArlDmic) | reported |
| S5 | `-s0ixacnortc` | NVRAM | on AC: no RTC maintenance dark wakes (HP 840 G8 recommendation) | low (timed wakes don't fire on AC) | reported |

Not staged, worth doing first (other owners):
* the DMC core (XeGfx, staged elsewhere);
* finding what keeps a core in C0 at idle (root tools);
* the SMCSuperIO EC test above.

## 5. Install / rollback / verify

```
cd ~/hackintosh/usb/acpi-opt-20261215
bash validate_staged.sh                 # optional: re-check all changes on temp copies (no EFI writes)
bash install.sh --dry-run C2 C1         # shows the diff + ocvalidate, writes nothing
bash install.sh D0                      # then reboot, check
bash install.sh C2 C1                   # (or: bash install.sh acpi  = C1 C2 C3)
bash install.sh C3
bash install.sh C4                      # boot disk: have OCSAFE/OCGOP ready
bash install.sh X1                      # coordinate with the CPU-frequency work first
bash install.sh S1 | C5 | S2 …
```
* `install.sh`:
  * applies to EFI/OC and EFI/OCXE (`--profiles OC` for one). It backs up
    config.plist + ACPI/ (+ the kext Info.plist for C5) to
    `~/hackintosh/backups/acpi-opt-<ts>/` with sha256 sums;
  * edits a temp copy, runs ocvalidate, and aborts on any issue;
  * edits the config.plist current at install time, so concurrent Wi-Fi/CPU
    edits are kept;
  * needs no sudo, and never touches OCGOP/OCSAFE.
* `rollback.sh <backup-dir>`: a surgical undo of only that install's
  changes on the current config (keeps later edits by others). It removes
  SSDT-LPSSD3.aml and restores the kext plist. `--exact` restores the backup
  files verbatim; `--dry-run` previews.
* If a change breaks booting: F9 → "OpenCore SAFE (HP)" or
  `EFI/OCGOP/OpenCore.efi`, then run rollback.sh.
* Tested only against a scratch copy of the EFI: install `acpi C4 C5 D0` →
  surgical rollback gave the original plus an unrelated later boot-arg edit,
  kept; `--exact` gave byte-identical files.

After each reboot: `bash verify.sh` (add `--idle` for a 20 s PC-state / wakeup
/ IRQ sample on an idle machine). What to look for:

| ID | Check |
|---|---|
| D0 | `ioreg -rd1 -c S0ixStandby -w0 \| grep "PCIe link PM"` has entries ~30 s after boot. Read: RP09/SSD and RP05/NIC LnkCtl ASPM bits + CLKREQ, L1SS ctl, LTR; power state of 00:1e.0 / 00:1e.2 |
| C2 | verify.sh: `RP01/RP06 Scope errors: 0`; ACPI Error lines 8 → 0, Exceptions 6 → 2 (only the PciConfig exception + `\_GPE` warnings remain) |
| C1 | verify.sh: MCHC/SBUS "absent"; nothing else changes |
| C3 | verify.sh: `LPSSD3 loaded: yes`, no ACPI error naming UA00/SPI0/SOD3; with D0 the pcidump shows 00:1e.0 / 00:1e.2 in D3hot. Then compare `iorloop 2000 10` PC2/PC6 at idle with the baseline |
| C4 | verify.sh: RP09@6 and PXSX@0 show `pci-aspm-default = <02000000>`; D0 pcidump shows ASPM L1 enabled on both ends; no new IONVMeFamily timeout/reset lines over a day; disk benchmarks unchanged; idle PC residency |
| C5 | verify.sh: RP05/NIC no longer `pci-aspm-default = 0`; en0 stays up through a large transfer and an hour of idle; no RTL8111 errors |
| X1 | `sysctl -n machdep.cpu.signature` gives 460517 (0x706E5); `iorloop 2000 10` at real idle shows PC6/PC8/PC10 > 0; after a lid sleep `s0ix-status.sh` → "Halt window on the boot CPU" shows CC7 and PC10. Re-check the CPU-frequency results (single-core clocks, idle W) |
| S1-S5 | after a ≥ 10 min lid sleep: `bash ~/hackintosh/src/S0ixStandby/macos/s0ix-status.sh` (PC10 / SLP_S0 residency, `PCI-PM L1.2 last sleep`, `LPSS PCI power state`, `TPM CRB`). Touchpad, audio, NVMe, Wi-Fi and LAN must all work after the wake |

Baseline (from the task, at true idle): package ~8-10 W, PC2 ~47 %, PC3/6/8/10
= 0. During this session the machine was busy (other agents compiling, about
20-25 W, c0any 100 %, GT C0 ~10 %), so no clean idle number was taken here.

## 6. Proven vs speculative

* **Proven / verified offline**
  * inventory facts (ioreg, boot log);
  * the C2 mechanism (acpiexec 20160930 reproduces the exact RP01 error; the
    patch matches once per port; the patched table differs in 2 lines);
  * C3 AML behaviour in acpiexec 2016;
  * all config edits pass ocvalidate 1.0.8 on OC and OCXE copies and revert
    exactly;
  * the two existing patches are no-ops;
  * MCHC and SBUS are dead;
  * no interrupt storm.
* **Community-proven, not on this machine**: C4 (NVMeFix / pci-aspm-default),
  S1-S5 (S0ixStandby reports on TGL/ADL/RPL, not ARL), X1 for Deep Idle
  (SETUP.md: TGL HP 840 G8, RPL-U Latitude 5540, RPL-H MateBook 16s).
* **Speculative**: X1's effect on awake (non-sleep) PC residency on Arrow Lake; the size of any gain from C3 and C5 while awake; the
  SMCSuperIO/EC-timeout link; that C4 alone moves awake PC residency while
  the display has no DMC.

## Files

* `orig-dsl/`: decompiled current SSDTs. `current-aml/`: copies of the
  current EFI SSDTs + APIC.aml.
* `C2-rtd3-errfix/verify_patch.py`, `ssdt10-patched.aml`: offline check
  (not for the EFI; OC patches the live table).
* `C3-lpss-d3/SSDT-LPSSD3.dsl`, `.aml`.
* `apply_config.py`: apply/revert on a config copy (C1-C4, D0, S1-S5, X1); `--kext-plist` for C5.
* `config-snippet.plist`: the same entries for manual merging.
* `validate_staged.sh`, `staged-diffs/`: per-change diffs (ACPI /
  boot-args / RP09-NVMe props only, never PlatformInfo).
* `install.sh`, `rollback.sh`, `verify.sh`.
* `tests/run_acpiexec.sh` (`base|forced|new`), `tests/SSDT-TEST-NVS.*`
  (emulator-only helper, never for an EFI).
  * acpiexec 20160930 was built from the official tag in
    `~/hackintosh/downloads/acpica-2016/`
    (sha256 e54ba249…fd55 of R09_30_16.tar.gz).
* `tools/iorirq`: per-driver interrupt rates from IOReport (no root).
