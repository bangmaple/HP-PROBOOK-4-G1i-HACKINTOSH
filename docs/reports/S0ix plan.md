# S0ix plan: real S0ix during lid sleep, HP ProBook 4 G1i (Core Ultra 7 255H, Arrow Lake-H), 2026-12-16

Nothing was installed and no setting was changed. All work was read-only, apart from builds into my own tree (`~/hackintosh/src/s0ix-plan`) and the staging folder `~/hackintosh/usb/s0ix-plan-20261216`. The goal of this plan is the 6 W sleep itself. It is not about low-battery shutdown.

## Short answer

* **Why sleep draws ~6 W: the platform never leaves S0 idle.**
  * SLP_S0 has never counted on this machine. The LPIT counter at 0xfe00193c is still 0 since boot.
  * Awake idle right now is **7.3–8 W package, PC2 0–2 %, PC6/PC8/PC10 0 %** (IOReport `iorloop`).
  * Sleep at ~6 W is barely below awake idle. So Deep Idle is only halting the cores, and the package and SoC stay up.
  * Caveat (narcolepsyd, Meteor Lake on Linux): on MTL-class SoCs the SoC/IOE fabric power-gates only in s2idle, so PC2 while awake is normal even on Linux and Windows. The awake numbers are not evidence on their own. The sleep-time meter (step 0) is.
* **Blocker 1 (very likely, the first thing to fix): the CPU side never reaches C10.**
  * `Cpuid1Data` 55060A00 = 0x000A0655 is Comet Lake-S (desktop, model 0xA5). It doesn't even match the SMBIOS MacBookPro16,2, which is an Ice Lake-U, 0x706E5.
  * XCPM picks its MWAIT idle hints from the spoofed model. S0ixStandby SETUP.md has this measured on Raptor Lake-U and Raptor Lake-H, on the same machines:
    * Comet Lake: "core stops at C6 (CC7 0 %), package PC2 99 %".
    * Ice Lake: "CC7 99 %, PC10 99 %".
  * Without package C10, the SoC PMC's `CPU_C10_REQ` requirement is never met, so SLP_S0 can't assert, whatever the devices do.
  * The fix is acpi-opt **X1** (Ice Lake `E5060700`). It is not proven on Arrow Lake yet. The meter B boot measures it.
* **Blockers 2…n (unknown until measured): SoC and IOE devices.**
  * S0ixStandby 0.10.5 has no Arrow Lake PMC map. On ARL its "SLP_S0 blocker report" is `unavailable`, and its LTR tools are disabled.
  * **I built that report** (patch 02, `dfb5f163`). It covers both Arrow Lake PMCs (SoC-M and IOE-P) and the per-substate requirement masks, following Linux `intel_pmc_core` arl.c/mtl.c.
  * Most likely device blockers, from the evidence:
    * LPSS I2C left in D0 by VoodooI2C (LPSS_PG is an S0i2.0 requirement on TGL/ADL/RPL).
    * The Realtek PCIe link with ASPM forced off.
    * HDA/ACE under VoodooHDA.
    * The CSE/PTT.
* **Not blockers, or already handled:**
  * NPU 00:0b.0 (7D1D) and GNA are in D3 from firmware, and `-s0ixd3` keeps them there for sleep. This is the same as Linux `arl_h_d3_fixup`. **No NPU SSDT is needed.**
  * CNVi Wi-Fi gets D3 (`-s0ixwifipm`).
  * Nothing is on USB-C right now (TXHC has no devices), so TCSS should be idle if nothing is plugged in.
* **The display is probably not a sleep blocker, but it is unproven.**
  * Current Linux i915 on display version 14 always allows DC9. So `intel_display_power_suspend_late` → `intel_power_domains_suspend` takes the full deinit path: `icl_display_core_uninit`, all wells off, then `bxt_enable_dc9`, **with or without DMC firmware**.
  * The missing DMC (this boot: "Failed to load DMC firmware i915/mtl_dmc.bin (-2). Disabling runtime power management", proven) costs **awake** idle power (no DC5/DC6). It is not on the S0ix critical path.
  * The IOE PMC's `DISP_VNN_REQ` bit in the new report shows whether XeGfx's port really powers the display down at sleep.

## 1. What S0ixStandby 0.10.5 does at sleep (source read: `src/sleep-audit-s0ix/arl`, upstream 10e6f15 + patch 01)

**IOPlatformSleepAction** (after all drivers have slept; Deep Idle only, `IOPMSystemSleepType` 7):

* `-s0ixd3`: D3hot for driverless endpoints. Here: 00:04.0, 00:08.0 GNA, 00:0a.0 PMT, 00:0b.0 NPU, 00:16.0 HECI, 00:1e.0, 00:1e.2.
* Opt-in, by boot-arg:
  * `-s0ixhdapm`: HDA cAVS clock/power gating.
  * `-s0ixishpm`: ISH D0i3.
  * SOL D3: on by default, but there's no SOL device here.
  * `-s0ixlanpm` / `-s0ixlans0ix`: every PCI NIC to D3hot, bus mastering off.
  * `-s0ixlpssd3`: LPSS I2C/UART/SPI left in D0 by their driver go to D3hot. Private registers are saved and restored.
  * `s0ixltrignore=N`: PMC LTR_IGNORE.
  * `-s0ixl12` / `-s0ixclkpm`: PCI-PM L1.2 / CLKREQ on root-port links.
  * `-s0ixsataslumber`.
* Then, by default:
  * The HPET comparator fix.
  * The LPS0 `_DSM` sequence: Intel fns 1–6 (mask 0x7F), Microsoft 7/8 (0x181). `s0ixfn=` filters it.
* **IOPlatformQuiesceAction / ActiveAction** (interrupts off, right before and after the halt):
  * C-state MSR snapshot. That is patch 01: CC6, PC2, PC6, PC10 on 0xC5.
  * PM1/GPE wake status.
  * PPFEAR gating snapshot, but only if a `cpu-<model>` map exists in Info.plist.
  * LTR snapshot (`-s0ixpcidump`, TGL/ADL only).
* **Diagnostics** (ioreg class S0ixStandby):
  * `Last residency us`/% (SLP_S0).
  * `Last C-state percent` / halt window.
  * `PKG_CST_CONFIG_CONTROL`.
  * `Last SLP_S0 blockers at halt` / `Live SLP_S0 blockers` (PPFEAR names).
  * `Last LPM substates` (TGL offsets only).
  * `PCIe link PM` and LTR (`-s0ixpcidump`).
  * Wake GPEs, D3 lists, Wi-Fi PMCSR.
* **Missing for Arrow Lake:**
  * No `cpu-c5` PPFEAR map.
  * The LPM substate code uses TGL offsets (0x1C78…). It is correctly disabled for 0xC5, but that means there are no substate numbers.
  * No LPM status / requirement decoding at all. Upstream never had it.
  * No IOE PMC. On MTL/ARL, TCSS and the display VNN live there.
  * No LTR map for 0xC5, so `s0ixltrignore` and the LTR report are refused.
  * No C-state meter for 0xC5. Patch 01 fixes that.

## 2. Patch 02: ARL two-PMC blocker report (staged, `usb/s0ix-plan-20261216/s0ix-arl-pmc`, sha256 `dfb5f163…`)

The registers and names come from Linux master (fetched 12-16, `downloads/linux-pmc-202612161326`). Arrow Lake-H = `arl_h_pmc_dev`, which uses `mtl_socm_reg_map` + `mtl_ioep_reg_map`. 00:14.2 here is 8086:**777f** = `PMC_DEVID_ARL_SOCM`.

| PMC | Base | Owns |
|---|---|---|
| SoC-M | PWRM 0xfe000000 (LPIT − 0x193C; SSRAM+0x14 must agree) | XHCI, CNVi, LPSS, ACE/HDA, ISH, CSE, GNA, PCIe/LTR inputs, CPU_C10 handshake |
| IOE-P (0x7ecf) | SSRAM+0x68 → its SSRAM+0x14 | TCSS, DISP_VNN_REQ, TBT/TMU PLLs, USB_DEVICE_ATTACHED |

What it reads, for each PMC:

* LPM status latched (0x1700, 14 dwords) and live (0x175C).
* LPM_EN / LPM_PRI.
* Substate residency (0x17A0 + 4·mode).
* PPFEAR (0x1D90).
* PM_CFG, for the read lock.

The requirement masks come from PMT telemetry, found through the SSRAM DVSEC with Linux's index math (`pmc_core_pmt_get_lpm_req`). The output is in ioreg:

* `ARL PMC`: setup line.
* `ARL key status now` / `ARL blockers now (awake)`: refreshed every 10 s.
* **`ARL last sleep`**: blockers per substate at the halt (live status at the quiesce action), key status at the halt, substate residency in ms, raw dwords, latched status.
* The SoC PPFEAR names through the stock `Last SLP_S0 blockers at halt`.

The patch also adds the MTL/ARL LTR map, so `-s0ixpcidump` and `s0ixltrignore=N` work on 0xC5. It contains everything in meter B.

Build and risk:

* **Builds:** reproducible. The patch-01 tree rebuilds the installed a882c650 exactly. Patch 02 builds twice to the same binary, and also rebuilds identically from a fresh copy.
* **Safety:** read-only MMIO. The one new path runs 30 s after boot: it maps 00:14.2 BAR0, the IOE SSRAM header and an IOE PMC page, which is what Linux does on every ARL-H boot. `-s0ixnoarl` turns it off.
* **Unverified on hardware:**
  * The discovery path.
  * Whether firmware locks the PMC reads. `ARL PMC` would say `LOCKED`.
  * The VNN_REQ bit polarity. The report uses Linux's "1 = met" convention.

## 3. Evidence now (read-only, boot 12-16 13:08)

| Item | State | Status |
|---|---|---|
| SLP_S0 counter | 0 since boot; `slpS0Percent 0` for every metered sleep | proven |
| Awake package | 7.3–8 W, c0any 97–100 %, PC2 ≤ 2 %, PC6/8/10 0 | proven (iorloop 2 s × 5) |
| CPUID | `machdep.cpu.signature` 656981 = 0xA0655 (CML-S); OC and OCXE `Cpuid1Data 55060a00…` | proven |
| PKG_CST_CONFIG (E2) | "limit PC10, locked" (HP-NOTES 12-15), so it is not a firmware cap. Linux also clears C1 auto-demotion for s2idle, but that can't be done here (CFG lock) | noted |
| Running S0ixStandby | the 0.10.5 release (`C-state meter = No`). Meter B a882c650 is on OCBOOT (OC and OCXE), not booted yet | proven |
| Display DMC | not loaded, runtime PM disabled (this boot's kernel log) | proven; awake-idle cost |
| Display at sleep | i915's suspend_late path powers the core down and enables DC9 without DMC (Linux source). Whether XeGfx's port completes it (overnight: `raw-wakerefs=1` warning, pipe C kept on the LG) is unknown | speculative → IOE `DISP_VNN` will show |
| NPU / GNA / DTT / PMT / HECI / UART / GSPI | D3hot by `-s0ixd3` (`D3 devices`) | proven |
| I2C0/I2C1 (touchpad, touchscreen; VoodooI2C polling) | bound, so `-s0ixd3` leaves them in D0. No `-s0ixlpssd3` | proven; blocker status measured by patch 02 |
| Realtek LAN (RP05) | `pci-aspm-default = 0` on RP05 and the NIC (ASPM off). en0 is inactive now | proven; blocker likely even without a cable (no L1) |
| HDA 00:1f.3 | VoodooHDA, no `-s0ixhdapm` (that flag writes TGL cAVS registers; unverified on ARL ACE) | open |
| USB-C (TXHC 00:0d.0) | AppleUSBXHCIPCI bound, no devices now. TBT DMA functions are firmware-disabled | low |
| Boot-args | 618 bytes. There is room again (keep < 1000) | proven |
| Touchpad polling timer | irrelevant inside Deep Idle (CPUs halted). Not a sleep blocker | reasoned |

## 4. The plan: one change per boot, each with its own measurement

**Test protocol (T30)**, the same for every step:

1. Prepare: on battery. Unplug USB-C/HDMI displays, Ethernet and USB devices. Turn the Magic Trackpad off.
2. Run `zsh ~/hackintosh/usb/s0ix-plan-20261216/s0ix-report.sh before`.
3. Close the lid for **30 min**.
4. Open it and run `s0ix-report.sh after` within 10 min.
5. Drain:
   * `%/h = Δ% × 2`.
   * Watts ≈ `ΔCurrentCapacity(mAh) / 1000 × 11.4 V × 2`.
   * Today's baseline is ~12.5 %/h (~6 W). Target is < 2 %/h, and S0ix-class is < 1 %/h.

The `Last …` / `ARL last sleep` values describe the last sleep segment only. With today's drain there are ~6 ECWK battery dark wakes in 30 min, so read `Sleep count` too.

| # | Change | Why | What to read | Pass | Install / rollback |
|---|---|---|---|---|---|
| 0 | **none: just boot** (meter B is already on OCBOOT) | baseline with the C-state meter | `ARL C-state probe = ok`; T30: `Last C-state percent` | expected PC2 ≈ 99 %, PC10 0 (confirms the CPUID cap). If PC10 is already high, skip step 2 | booted from OCXE. Panic at boot → OC profile, then `bash usb/sleep-audit-20261215/install-sleep-audit.sh s0ix-back OCXE` |
| 1 | **patch 02** `install-s0ix-plan.sh pmc OCXE` | names every SoC/IOE requirement not met at the halt, per substate | after 1 min: `ARL PMC` (reads open, requirements ok). T30: `ARL last sleep` → `Key status at halt`, `Blockers at halt` | report present; expect `SoC CPU_C10 NO` + a device list | `pmc-back OCXE`. Hang or panic ~30 s after boot → OC, `pmc-back OCXE` |
| 2 | **X1 Cpuid1Data Ice Lake** `bash usb/acpi-opt-20261215/install.sh X1` (OC+OCXE; alone) | removes the PC2 cap (the biggest lever) | `sysctl machdep.cpu.signature` = 460517; awake `usb/cpu-freq/pl-tools/iorloop 2000 10` PC6/PC10 > 0; T30 `Last C-state percent` PC10, `CPU_C10 ok` | PC10 ≫ 0 in sleep; drain well below 12 %/h. Recheck CPU clocks, HWPFix and ctra2 (the XCPM P-state table changes) | `bash usb/acpi-opt-20261215/rollback.sh <backup>` |
| 3a | `-s0ixlpssd3` (`install-s0ix-plan.sh arg-add -s0ixlpssd3 OCXE`) | VoodooI2C leaves I2C0/I2C1 in D0; LPSS_PG is required for S0i2.0 on TGL/ADL/RPL | `LPSS_PG`/`LPSS_D3` → ok; touchpad and touchscreen work after wake | key turns ok, no input loss | `arg-del -s0ixlpssd3 OCXE` |
| 3b | `-s0ixlanpm` (Realtek D3hot for the halt only; the link drops to L1 by PCI-PM even with ASPM off) | the RP05 link never sleeps (ASPM forced off) | `SPx_PG` / `PCIE_DEEP_PM` / `PCIE_CLKREQ` → ok; Ethernet works after wake | key ok | `arg-del`. Alternative: acpi-opt C5 (driver ASPM on, also helps awake) |
| 3c | `-s0ixpcidump` (read-only; can ride along with step 1), then `s0ixltrignore=<bit>` (narcolepsyd: LTR ignore was one of two keys on MTL) | if `PLT_GREATER(LTR)` is NO: some IP's LTR is too short | `PCIe link PM` / LTR list. Bit = MTL LTR index (README table) | PLT_GREATER ok | `arg-del` |
| 3d | `-s0ixl12 -s0ixclkpm` (acpi-opt S1) | NVMe link L1.2 for the halt | `PCI-PM L1.2 last sleep`; the PCIe keys | ok, no NVMe errors | `arg-del` both |
| 3e | `-s0ixtpmidle` | if `CSE_PG`/`CSE_VNN` is NO (firmware TPM keeps CSE awake) | CSE keys | ok | `arg-del`. Last resort: disable PTT in BIOS (macOS-only) |
| 3f | audio | only if `ACE_PG`/`ACE_D3` is NO | ACE keys | | research first: `-s0ixhdapm` writes TGL cAVS registers, unverified on ARL ACE. Prefer VoodooHDA → D3 at sleep (audio agent) |
| 3g | display / TCSS | only if IOE `DISP_VNN` or `TCSS_PG` is NO with nothing plugged in | IOE keys, `ARL IOE IPs powered at halt` | | display agent (brief below); TCSS: try `s0ixfn=0x198` (the IOM DPOF `_DSM` fn 5 issue, PLATFORMS.md) |
| 3h | CNVi | only if `CNVI_PG/D3/V1P05` is NO | | | ForbiddenItlwm sleep guard (sleep-audit E, rebase onto the current stage) |
| 4 | awake idle (separate goal): **XeGfx core-x6b + embedded mtl_dmc.bin** | DC5/DC6 awake. Not needed for S0ix itself | no "Failed to load DMC"; awake iorloop PC6+ | display agent; one merged core only (pitfalls memory) | `install-video-system.sh` core-back |

The order is fixed for 0 → 1 → 2, because they are cheap, measurement-first and remove the CPU cap. After step 2, take 3a–3h in the order the `Key status at halt` shows them NO, one per boot. When `Blockers at halt` for S0i2.0 reads `none`, SLP_S0 should count. `Last residency %` and `Substate residency this sleep` then confirm it.

Speed-up option, less careful: skip step 0 and install patch 02 directly. It contains meter B. A boot-time panic in meter B would come at kext start, while a problem in patch 02 would come ~30 s later, so the two can still be told apart.

## 5. Brief for the display agent (do not build here)

1. **Verify XeGfx's s2idle suspend really reaches `icl_display_core_uninit` + `bxt_enable_dc9`** on the merged core x6b (b46429e3), in `xg_i915_pm.c` → i915 `suspend_late`.
   * Log these before D3hot: `DC_STATE_EN` 0x45504 (expect DC9 bit 3), `HSW_PWR_WELL_CTL1/2` 0x45400/0x45404 (expect 0), and any `intel_power_domains_verify_state` / "power well on" warnings.
   * Find where `i915 raw-wakerefs=1 wakelocks=1 on cleanup` comes from. Its text is i915's `intel_runtime_pm_driver_release` check. With no DMC, i915 holds a POWER_DOMAIN_INIT wakeref that `intel_dmc_suspend` drops, so a raw wakeref left at suspend points at the port.
   * Check whether pipe C on the LG (TC port) is actually disabled by `intel_display_driver_suspend`. The report's IOE `DISP_VNN` and `TCSS_PG` keys are the hardware-side check.
2. **DMC for awake idle (step 4):** rebuild core-x6b with `XEGFX_FW_EXTRA=mtl_dmc.bin`, the same method as `usb/arc-xegfx/video/core-dmc` (80b938d5).
   * Risk: with DC5/DC6 allowed, XeGfxAccel's direct PLANE_SURF writes through its own BAR map (no i915 power reference) could hit a powered-down display. Hold a display wakeref while the accel worker writes, or test with `enable_dc=0` first. With that setting, sleep still uses DC9.

## 5b. Web leads checked 12-16 (fetched as untrusted data: `downloads/s0ix-leads-1404`, `downloads/linux-pmc-202612161326`)

| Lead | What it says | Applies here? | Action |
|---|---|---|---|
| labrouss/S0ixStandby PR #11 (HPET MAIN_CNT == CMP == 0 standing match keeps SLP_S0 0 at PC10 99 %) | AppleHPET stops the HPET and leaves comparators at 0; the PCH sees a standing match and won't enter S0i2.0. ADL-P: SLP_S0 99 % after clearing them | **Already in our builds.** The PR was closed and the fix shipped in S0ixStandby as the default "HPET comparator fix" (0.5.15+, in 0.10.5, meter B and dfb5f163). This boot's ioreg: `HPET comparator fix = on … cleared 4 comparator(s)` | none (no patch 03 needed) |
| vikenzo196/S0ixSleep 0.1.4 (PCIe L1.2 in sleep: package PC3 → PC10; NVMe on CPU root port 00:06.0) | macOS never enables L1 substates; a D3hot endpoint in plain L1 keeps CLKREQ asserted and holds PC3. It enables PCI-PM L1.2 inside the wait with Linux's timing values | The same design is already in S0ixStandby as `-s0ixl12 [-s0ixclkpm]`, credited to S0ixSleep, not model-gated. Our NVMe is also on 00:06.0, **but** its L1SS ctl1 is already 0x40780007 (PCI-PM L1.2, L1.1 and ASPM L1.2 on, set by firmware), so `-s0ixl12` will likely report "already on". S0ixSleep's requirement decoding uses the TGL layout + PEP `_DSM`, not MTL/ARL | keep as step 3d; don't install S0ixSleep alongside S0ixStandby (two owners of the same platform actions) |
| S0ixStandby README/SETUP.md CPUID table | Coffee/Comet spoof: XCPM stops at core C6 in Deep Idle (PC2/PC6); Ice Lake E5060700: CC7/PC10 99 % (TGL, RPL-U, RPL-H) | yes: our spoof is Comet Lake 0xA0655 | **X1 stays the first real fix** (step 2) |
| blackrion/hackintosh-matebook14-tahoe #27 (Meteor Lake) | S0ixStandby's GPU recovery code excludes Meteor Lake; wake, package residency and restored scanout are separate results; "boot-dependent" S0ix | Our GPU resume is XeGfx's own i915 PM, and S0ixStandby's GPU reset is off (`-s0ixnogpureset`), so the exclusion doesn't matter. Lesson kept: judge each sleep by meter + PMC report, not by "it woke up" | none |
| narcolepsyd blog (Core Ultra 155U, Linux) | S0ix from 0 → 93 % (S0i2.2) after (a) loading the GbE driver so GBE power-gates and (b) **LTR ignore on five PMC entries**. The SoC↔IOE die-to-die link, sideband routers and PCIe fabric gate only in s2idle | No Intel GbE here (Realtek on RP05). LTR is a likely MTL-class blocker: patch 02 now allows `s0ixltrignore` on 0xC5, with the Linux MTL bit order | step 3c moved up: run `-s0ixpcidump` together with the patch 02 boot (it is read-only); if `PLT_GREATER(LTR)` is NO at the halt, ignore the offending LTR bits |

**Final ordered fix set:**
0. Boot meter B (installed) → T30.
1. `install-s0ix-plan.sh pmc OCXE` (dfb5f163) + `arg-add -s0ixpcidump OCXE` (read-only) → T30.
2. **X1 Ice Lake CPUID** (`acpi-opt install.sh X1`) → T30.
3. By the report, one per boot: `s0ixltrignore=<bits>` (LTR), `-s0ixlpssd3`, `-s0ixlanpm`, `-s0ixtpmidle`, `-s0ixl12 -s0ixclkpm`, then display/TCSS/audio/CNVi.

**No patch 03:** every applicable item from the leads already exists in dfb5f163.

## 6. Ruled out / not recommended

* **NPU SSDT:** not needed. The NPU and GNA are already D3hot from firmware and from `-s0ixd3`, which is what Linux does for ARL-H.
* **Low-battery shutdown:** not the topic (user). It doesn't change S0ix.
* **E2 C1 auto-demotion change (Linux `cnl_suspend`):** the MSR is CFG-locked. Don't write it.
* **Hibernation:** a separate fallback (`usb/hibernation-20261215`). It doesn't fix S0ix.
* **SSDT-LIDWAKE:** keep it disabled. It isn't related to S0ix.

## Files

* `~/hackintosh/usb/s0ix-plan-20261216/`:
  * `README.md`, `SHA256SUMS`
  * `install-s0ix-plan.sh`, `s0ix-report.sh`
  * `s0ix-arl-pmc/` (kext dfb5f163, patch 02, table generator)
* Source: `~/hackintosh/src/s0ix-plan/tree` (patch-01 tree + patch 02), `~/hackintosh/src/s0ix-plan/tools/gen_arl_tables.py`.
* Linux reference (untrusted download, read as data): `~/hackintosh/downloads/linux-pmc-202612161326/`.
