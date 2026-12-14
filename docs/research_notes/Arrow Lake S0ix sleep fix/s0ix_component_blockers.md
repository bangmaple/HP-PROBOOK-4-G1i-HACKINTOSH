# Per-component S0ix (SLP_S0 / Deep Idle) blockers under macOS on Arrow Lake-H / Meteor Lake

Target machine: HP ProBook 4 G1i 14, Core Ultra 7 255H (ARL-H). Research date 2026-12-14. Main sources: labrouss/S0ixStandby docs (README, FINDINGS, BOOT-ARGS, SETUP, CHANGELOG, DeepIdleInputWake README; raw files fetched 2026-12-14), the Fromnowon/ThinkBook-14-G7-IAH-Hackintosh repo (Core Ultra 9 285H, ARL-H, the only public ARL-H macOS S0ix success found), and Linux `drivers/platform/x86/intel/pmc/{arl.c,mtl.c,core.h}`.

Important context: none of the 18 S0ixStandby issues covers Meteor Lake or Arrow Lake ([issues list](https://github.com/labrouss/S0ixStandby/issues?q=is%3Aissue)). PLATFORMS/STATUS list only TGL/ADL/RPL/CML/KBL. So most S0ixStandby blocker knowledge is carried over from TGL/ADL/RPL. The ThinkBook repo is the only ARL-H proof point.

## 1. Typical PMC/SLP_S0 blockers and how to diagnose them (S0ixStandby tools, LPM requirement table, Linux pmc_core comparison)

### Takeaway
On ADL/RPL the blockers come in three layers, fixed in order: (a) the CPU/package never reaches PC10 (wrong CPUID spoof, display power wells, driverless CPU-side PCI functions in D0); (b) PC10 but SLP_S0 = 0 (the HPET comparator match, AMT SOL, firmware TPM, itlwm Wi-Fi, I219, card reader, HDA CGCTL); (c) SLP_S0 but no S0i3 (ISH, HDA power gating). S0ixStandby's register-level LPM decoding uses TGL/ADL/RPL offsets. Arrow/Meteor Lake use a different PMC map (latched LPM status at PWRM+0x1700, 14 maps, requirements over PMT telemetry), so its "blocker" lists on ARL are heuristic only. The SLP_S0 residency (from ACPI LPIT) and the C-state numbers remain the reliable metrics.

### Cited Findings
- S0ixStandby's ranked symptom table: "Core CC7 0 %, package at PC2/PC6" → CPUID spoof (use Ice Lake). "PC10 low, display power wells on" → graphics driver. "PC10 99 %, SLP_S0 0" → a PCH block still on: Wi-Fi on itlwm, Ethernet, audio (`-s0ixhdapm`), card reader, ISH, or BIOS not set to Modern Standby. "SLP_S0 but no S0i3.0" → ISH (`-s0ixishpm`), audio power gating (`s0ixhdapg=0`) — [S0ixStandby README](https://github.com/labrouss/S0ixStandby/blob/main/README.md)
- Diagnostics: `sudo bash macos/s0ix-status.sh` (its last section is `s0ix-suggest.sh`), `s0ix-test.sh quick|night|pci`, `pmc-dump.sh`, `pmc-sleep-diff.sh` (IOReport `pmtelemetry_cpu` counters across one sleep), `lpm-status.sh`, and `-s0ixpmcdump` / `-s0ixpcidump` boot-args. "If nothing fits and Linux runs on the machine, compare its PMC requirement table with the macOS halt snapshot (FINDINGS §17)" — [README](https://github.com/labrouss/S0ixStandby/blob/main/README.md), [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- Method from FINDINGS §17: "take the BIOS requirement rows of the enabled substates, and look only at bits required, set under Linux and clear under macOS. The `Last SLP_S0 blockers at halt` list is a heuristic of blocks still powered and doesn't use the BIOS table (on this machine it still lists GBE, ISH, CSE and CNVI while S0i2.0 is reached)" — [FINDINGS §17](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- PC2 stuck with a quiet PCH (FINDINGS §19, ThinkBook 14 G6 RPL-H): `pmc-sleep-diff.sh` showed `PC6_PC10_TARGET` +0, so the cause was on the CPU side. "`-s0ixd3` alone: PC2 99 % → PC10 97 %": it put DPTF (00:04.0), GNA (00:08.0), the Type-C xHCI (00:0d.2) and an SD reader into D3hot. "None of them is in the PCH blocker list." — [FINDINGS §19](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- HPET: AppleHPET leaves T0–T3 comparators at 0 with the counter stopped. The standing match keeps the PMC before S0i2.0 at PC10 99 %. The fix is on by default since 0.5.15 (`-s0ixnohpetfix` turns it off). The relevant bit is named "`ITSS_CLK_SRC_REQ_STS` in Intel's Meteor Lake map" — [FINDINGS §14](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- AMT Serial-over-LAN (00:16.3) kept in D0 by Apple16X50Serial blocks CSME gating. It goes to D3hot by default since 0.5.15 — [FINDINGS §14](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- Firmware TPM (PTT): if CSE stays requested at the halt, the fix is to disable PTT in the BIOS (SLP_S0 98.7 % on Comet Lake), or to try the untested `-s0ixtpmidle`. "the CSME works the same way on later platforms" — [FINDINGS §18](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md), [SETUP](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md)
- ADL/RPL DPOF latch: Intel `_DSM` fn 5 writes the Type-C IOM DPOF bit, which holds PC2/PC3 until reboot. Fix with `s0ixfn=0x198` or a DPOF rename. Tiger Lake is not affected — [FINDINGS §13](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- PMC register maps differ by generation (Linux core.h). TGL: `TGL_LPM_STATUS_OFFSET 0x1C3C`, `TGL_LPM_LIVE_STATUS_OFFSET 0x1C5C`, `TGL_LPM_NUM_MAPS 6`. MTL (also used by ARL): `MTL_LPM_STATUS_LATCH_EN_OFFSET 0x16F8`, `MTL_LPM_STATUS_OFFSET 0x1700`, `MTL_LPM_LIVE_STATUS_OFFSET 0x175C`, `MTL_LPM_EN_OFFSET 0x1798`, `ADL_LPM_NUM_MAPS 14`. The SLP_S0 counter on CNP-style PCHs is at 0x193C and on ADL at 0x1098 — [Linux core.h](https://raw.githubusercontent.com/torvalds/linux/master/drivers/platform/x86/intel/pmc/core.h)
- S0ixStandby's LPM tooling is written for TGL offsets: `lpm-status.sh` reads "latched registers (`PWRM+0x1C3C`) … live registers (`PWRM+0x1C5C`)". `s0ixltrignore` and the `-s0ixpcidump` PMC LTR decode are "TGL / ADL / RPL only" — [CHANGELOG](https://github.com/labrouss/S0ixStandby/blob/main/CHANGELOG.md), [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- The MSR-based C-state meter reads only "a whitelist of Intel client models (Haswell-ULT to Meteor Lake)" (0.1.4 note). No later note mentions Arrow Lake — [CHANGELOG](https://github.com/labrouss/S0ixStandby/blob/main/CHANGELOG.md)
- Linux ARL-H: `arl_h_pmc_dev` uses `mtl_socm_reg_map` with PMCs MAIN + IOE (no separate PCH die). LPM requirements come from PMT telemetry (`lpm_req_guid`), not a fixed requirement offset. `ARL_LPM_REG_INDEX` = {0,4,5,6,8,9,10,11,12,13,14,15,16,20} — [Linux arl.c](https://raw.githubusercontent.com/torvalds/linux/master/drivers/platform/x86/intel/pmc/arl.c)
- MTL-SoC-M LPM status names include `LPSS_D3_STS`, `LPSS_PGD0_PG_STS`, `ISH_PGD0_PG_STS`, `ISH_D3_STS`, `CNVI_PGD0_PG_STS`, `CNVI_D3_STS`, `XHCI_D3_STS`, `USB2_PLL_OFF_STS`, `USB3_PLL_OFF_STS`, `ACE_PGD0..8_PG_STS`, `ACE_PLL_OFF_STS`, `PCIE_CLKREQ_REQ_STS`, `GNA_D3_STS`. TCSS appears only in the IOE maps — [Linux mtl.c](https://raw.githubusercontent.com/torvalds/linux/master/drivers/platform/x86/intel/pmc/mtl.c)
- ThinkBook 14 G7+ (ARL-H 285H) reports SLP_S0 99.6 % over a 68 h battery sleep while "最后一次停机的 PMC 阻塞域为 13 项" (the last halt still listed 13 PMC blocker domains). After the DMIC work, "`Last SLP_S0 blockers at halt` 精确保持原有 11 项" (stayed at exactly 11). So the blocker list stays non-empty on ARL even when SLP_S0 is about 99 % — [ThinkBook docs/status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)

### Inferences
- On the HP (ARL-H), judge progress by SLP_S0 % (LPIT counter), PC10 % and CC7, not by S0ixStandby's "blockers at halt" or `lpm-status.sh`. Those decode TGL-layout registers, and the ThinkBook result shows the list is not a verdict on ARL.
- For a real requirement diff on ARL-H, use Linux: `cat /sys/kernel/debug/pmc_core/substate_requirements`, `substate_status_registers`, `substate_live_status_registers`, `ltr_show`, `pch_ip_power_gating_status` (pmc_core debugfs; Linux ARL-H support uses the MTL SoC-M map). Compare with a macOS halt dump read at the MTL offsets (0x1700 latched, 0x175C live). That last step would need a custom read or an S0ixStandby change; it is not yet supported.
- Because the C-state whitelist may stop at Meteor Lake, check whether `s0ix-status.sh` shows PC10/CC7 at all on the 255H. If not, use `sysctl machdep.xcpm.deep_idle_last_stats` (mentioned in SETUP).

### Gaps
- No source confirms whether S0ixStandby's C-state MSR whitelist or PMC dump includes Arrow Lake model 0xC5. The CHANGELOG line dates from 0.1.4 and was not rechecked against the current source.
- I did not find a published per-bit ARL-H LPM requirement table dump from any macOS machine.
- The meaning of "S0ix `mode=3`" in the ThinkBook docs was not determined.

## 2. VoodooI2C: polling vs GPIO interrupt, LPSS D3 PM patch, INTC105E GPIO interrupts

### Takeaway
Polling has two costs. The touchpad cannot wake the machine from Deep Idle, and the LPSS I2C controller stays in D0 unless something puts it in D3. INTC105E (ARL-H/U GPIO, same hardware as MTL-P) GPIO interrupts were made to work on the ARL-H ThinkBook with a VoodooGPIO patch: 3-bit PAD_OWN, a per-community GPI_IS offset, a 32-bit interrupt-status clear, and a fix to the context-restore loop (`communities->` → `community->`). The same machine carries an LPSS PCI D3 PM patch for VoodooI2C 2.9.1. The generic alternative is S0ixStandby's `-s0ixlpssd3`.

### Cited Findings
- ThinkBook patch stack, all marked "已固化生产" (in production):
  - `voodoo-i2c/lpss-pm/0001-controller-lpss-d3-pm.patch` on VoodooI2C 2.9.1: "`I2C0` (`8086:7778`) LPSS PCI D3 PM 电源门控与上下文恢复，消除睡眠阻塞" (I2C0 LPSS PCI D3 power gating and context restore, removing a sleep blocker).
  - `voodoo-i2c/gpio-intc105e/0001-voodoogpio-intel.patch` + `VoodooGPIOMeteorLakeP.*` on VoodooGPIO 733dc8: "Intel Arrow/Meteor Lake `INTC105E` GPIO 中断与 3-bit PAD_OWN 适配" (INTC105E GPIO interrupts and 3-bit PAD_OWN support).
  - `goodix-hid` patches: Goodix wake and sleep-gating state reset.
  — [ThinkBook patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)
- How the LPSS patch works:
  - It applies only if config dword 0 == `0x77788086`.
  - It calls `enablePCIPowerManagement(kPCIPMCSPowerStateD3)` instead of forcing D0, which lets IOPCIFamily put the controller in D3.
  - Before power-off it saves LPSS private RESETS, active/idle LTR (`LPSS_PRIV+0x10/0x14`) and remap (`+0x40/0x44`), then asserts reset.
  - After D0 it restores them and sets `ArrowLakeLPSSContextRestored`.
  - It also returns early if mapMemory fails on wake.
  — [0001-controller-lpss-d3-pm.patch](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/patches/voodoo-i2c/lpss-pm/0001-controller-lpss-d3-pm.patch)
- What the VoodooGPIO patch changes:
  - Adds `PINCTRL_FEATURE_3BIT_PAD_OWN` for community revision ≥ 0x110, with a per-pad PADOWN read masked with 7.
  - Lowers the debounce/1K-PD feature threshold from rev 0x94 to 0x92.
  - Makes the `is_offset` per community, defaulting to 0x100.
  - Mask-and-clear writes `0xffffffff` instead of `0xffff` to GPI_IS.
  - Fixes the interrupt-mask restore loop, which used `communities->` instead of `community->`.
  - Relaxes `start()` so it no longer requires groups/functions data.
  - Adds logging of padcfg0/hostown/host_owned/locked at registration.
  — [0001-voodoogpio-intel.patch](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/patches/voodoo-i2c/gpio-intc105e/0001-voodoogpio-intel.patch)
- ThinkBook hardware status: "Goodix GXTP5100 GPIO 中断触控板、LPSS D3 PM、唤醒与手势" works (GPIO-interrupt touchpad, LPSS D3 PM, wake and gestures). Device IDs: "GPIO 中断 + `8086:7778–777B` I2C, ACPI 路径 `\_SB.PC00.I2C0.TP00`" — [ThinkBook status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- ThinkBook kext list includes "ThinkBookI2CArrowLakeH.kext — Arrow Lake-H I2C0-I2C3 (7778-777B) codeless personality for VoodooI2C 2.9.1" and loads VoodooGPIO from VoodooI2C's PlugIns. Boot-args contain no `-vi2c-force-polling` — [ThinkBook config/build_config.py](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/config/build_config.py)
- Linux: "Intel Arrow Lake-H/U has the same GPIO hardware than Meteor Lake-P" and adds `INTC105E` to pinctrl-meteorlake (commit a366e46d) — [kernel commit mirror](https://tangled.org/tjh.dev/kernel/commit/a366e46da10d7bfa1a52c3bd31f342a3d0e8e7fe)
- S0ixStandby `-s0ixlpssd3` (0.9.1, experimental): LPSS I2C/UART/SPI functions on 00:15.x/00:19.x/00:1e.x that their driver left in D0 go to D3hot for the halt. Config header and LPSS private registers (BAR0+0x200, 9 dwords) are saved and restored before the driver wakes. "For VoodooI2C touchpads, which `-s0ixd3` skips because they have a driver." ThinkPad E16 Gen 3 (RPL-H): `LPSS_PG_STS` and `IS_D3_STS` met, touchpad fine after every wake. `s0ix-suggest.sh` suggests it when LPSS blocks and VoodooI2C is loaded — [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md), [CHANGELOG 0.9.1](https://github.com/labrouss/S0ixStandby/blob/main/CHANGELOG.md)
- Wake: "A trackpad running in polling mode cannot wake the system from Deep Idle." DeepIdleInputWake arms an existing GPIO or APIC interrupt: it unmasks the VoodooGPIO pin and reopens the GPIO controller's IOAPIC line. It cannot "turn a polling device into an interrupt-driven device". `-vi2c-force-polling` forces polling — [DeepIdleInputWake README](https://github.com/labrouss/S0ixStandby/blob/main/DeepIdleInputWake/README.md); SETUP: "A trackpad in VoodooI2C polling mode can't wake" — [SETUP](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md)
- Background: GPIO pinning on VoodooI2C can silently fail and fall back to polling (Comet Lake ZenBook Duo thread) — [Qonfused issue #24](https://github.com/Qonfused/ASUS-ZenBook-Duo-14-UX481-Hackintosh/issues/24)

### Inferences
- For the HP:
  - Port the ThinkBook VoodooGPIO patch (3-bit PAD_OWN plus the GPI_IS fixes), together with the `VoodooGPIOMeteorLakeP` community tables, which are not reproduced here and must be taken from the repo.
  - Then remove `-vi2c-force-polling`.
  - The LPSS patch matches only `0x77788086` (I2C0). If the HP touchpad sits on I2C1 (`7779`), the device-ID check must be widened.
  - Or skip the patch and use `-s0ixlpssd3`, which covers any 00:15.x function.
- Using both the VoodooI2C LPSS PM patch and `-s0ixlpssd3` could double-handle the same function. Pick one. Untested combination.
- I found no public "Honor custom VoodooGPIO with clear-interrupt fix". The ThinkBook patch includes the equivalent interrupt-status clear changes (32-bit GPI_IS clear, correct IS offset).

### Gaps
- No source located for an "Honor" VoodooGPIO fork, or for a "tb14" repo distinct from Fromnowon's. Searches returned nothing.
- The HP's INTC105E community layout and whether its touchpad pad is host-owned were not verified. Check with the patch's registration log.

## 3. AirportItlwm/CNVi during S0ix; Intel BT idle suspend (IntelBluetoothFirmware 2.5.4 / PR #3)

### Takeaway
AirportItlwm (and ForbiddenItlwm) stop the adapter firmware at sleep, so CNVi Wi-Fi does not block SLP_S0. itlwm does not, and it blocks. `-s0ixwifipm` additionally puts the function into D3 through IOPCIFamily, reconnects after wake, and is used on RPL-H and on the ARL-H ThinkBook. Bluetooth must have its firmware loaded: a cold 8087:0033 in bootloader mode holds the USB2 PLL on. IntelBluetoothFirmware 2.5.4 (PR #3) adds a USB idle policy, tested only on an AX201. The tunable `ibtidle=<ms>`, with `ibtidle=0` disabling it, is the documented knob. No public report of a bluetoothd crash loop or fix exists.

### Cited Findings
- AirportItlwm sleep path calls `disableAdapter()` → `iwx_stop()` (DMA stop, APM stop, SW reset) but "The PCI function itself is never put in D3hot" — [FINDINGS §7, §10](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- itlwm 2.3.0's `setPowerStateOff()` "never stops the adapter, so the AX211 firmware stays live". This holds `LPM_STATUS_3[8]` (CNVi VNN request) and leaves SLP_S0 = 0 on ADL-P and RPL-U. Disabling itlwm gave S0i2.0 99.9 %. ForbiddenItlwm 0.7.0-beta.3 connected to an AP reached S0i2.0, and "Wi-Fi reconnected after wake". "`Last SLP_S0 blockers at halt` still lists CNVI there, so that list is not a reliable verdict for the Wi-Fi" — [FINDINGS §16](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- `-s0ixwifipm`: "Wi-Fi in D3 for the whole sleep, back by itself after wake". The older `-s0ixd3net` (direct PMCSR write) broke Wi-Fi resume — [FINDINGS §10](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md). "AirportItlwm with `-s0ixwifipm` was enough for the Raptor Lake CNVi (8086:51f1); CNVI stayed listed at the halt without blocking" — [FINDINGS §19](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- Cold CNVi Bluetooth: "8087:0033 left in ROM bootloader mode (no firmware loaded) holds `USB2PLL_OFF_STS` (`LPM_STATUS_0[18]`, S0i2.0 requirement) … Loading the firmware (IntelBluetoothFirmware + IntelBTPatcher + BlueToolFixup) cleared it" — [FINDINGS §16](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- IntelBluetoothFirmware "is a firmware loader only … BT sleep is Apple's USB suspend; xHCI is gated at the halt. No BT sleep code to fix there." On TGL, Linux reached 85 % S0ix with btusb blacklisted, so the BT driver is not required for S0ix — [FINDINGS §7, §10](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- lshbluesky releases: v2.5.3 (03 Nov) "Add BlazarU (hw_variant 0x1d) support and `ibt-0093-0041` firmware for `8087:0033`" (PR #2). v2.5.4 (05 Dec) "Allow USB idle suspend of the Bluetooth controller" (PR #3) — [releases](https://github.com/lshbluesky/IntelBluetoothFirmware/releases)
- PR #3 by rodgod-rr, merged 2026-12-05:
  - IntelBluetoothFirmware's on state requires only `kIOPMLowPower` from the USB device.
  - IntelBTPatcher (Monterey+) sets an idle policy on the BT interfaces and the 0x81/0x82 pipes.
  - Boot-arg `ibtidle=<ms>`, default 2000; `ibtidle=0` disables it. An `IdlePolicyMs` property shows when the policy is accepted.
  - Tested only on an AX201 (8087:0026), Dell G15 5530, Tahoe 26.7.3: about 7.6 W → 1.8–2.0 W package idle.
  - With a 50 ms timeout, "after about 1000 cycles the AX201 firmware stopped asking for remote wakeup". The author says other controllers are untested. No crash or bluetoothd problems are mentioned.
  — [PR #3](https://github.com/lshbluesky/IntelBluetoothFirmware/pull/3)
- lshbluesky/IntelBluetoothFirmware had 0 issues as of fetch. The only linked follow-up (rodgod-rr/Dell-G15-5530-Hackintosh#2) asks to port the change to BTLEAdvFixup (ForbiddenItlwm), which "is not supposed to co-exist with IntelBTPatcher". No crash report — [issues](https://github.com/lshbluesky/IntelBluetoothFirmware/issues?q=is%3Aissue), [G15 issue #2](https://github.com/rodgod-rr/Dell-G15-5530-Hackintosh/issues/2)
- The ARL-H ThinkBook runs IntelBluetoothFirmware/IntelBTPatcher v2.5.3, not 2.5.4, plus Eric-BlueToolFixup 2.7.5 and `-ibtcompatbeta`, and reaches 99.6 % SLP_S0 with BT on — [ThinkBook build_config.py](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/config/build_config.py), [status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- Linux has the same class of problem: a 2026 btusb patch "clear remote wake on idle Intel ACPI paths" lets autosuspend power down the port, and old Intel BT autosuspend bugs led to `btusb.enable_autosuspend=N` workarounds — [LKML patch](https://lkml.iu.edu/2603.2/07018.html), [lore autosuspend thread](https://lore.kernel.org/all/87mwq2lrsp.fsf@nemi.mork.no/T/)

### Inferences
- The bluetoothd crash loop on 8087:0033 is likely the untested-controller case the PR author warned about (BlazarU/AX211 vs AX201). Options, none tested publicly:
  - (1) Keep 2.5.4 with `ibtidle=0`, which in effect reverts the policy while keeping the other fixes.
  - (2) Try a longer `ibtidle` (for example 5000–10000).
  - (3) Stay on 2.5.3 like the ThinkBook, which gets about 99.6 % SLP_S0 without the idle policy. BT idle suspend mostly affects awake idle power; at the Deep Idle halt xHCI is gated anyway (FINDINGS §7).
- Do not combine IntelBTPatcher with ForbiddenItlwm's BTLEAdvFixup (per the G15 issue).
- For CNVi Wi-Fi on the HP: AirportItlwm + `-s0ixwifipm`, as on the ThinkBook and on RPL-H, is the proven pattern. Make sure the build is not itlwm.

### Gaps
- No public bluetoothd crash-loop report or fix for IntelBluetoothFirmware 2.5.4.
- Nothing found confirming AirportItlwm officially supports 8086:7740 (the user says it works). No ARL CNVi (as opposed to PCIe BE200) S0ix report under macOS.

## 4. NVMe L1.2/APST, HDA, ISH, TCSS/USB4 (XHCI/TXHC), GNA/NPU, Thunderbolt in D0

### Takeaway
macOS never programs PCIe L1 substates or CLKREQ#, so `-s0ixl12 -s0ixclkpm` is the fix for NVMe links holding PC3. HDA needs `-s0ixhdapm` (CGCTL) and `s0ixhdapg=0` for S0i3. The ISH needs `-s0ixishpm`, but only TGL/ADL ISH IDs are known. Driverless CPU-side functions (GNA/NPU, DPTF, TCSS xHCI/TBT DMA at 00:0d.x, IPU) must go to D3, either with `-s0ixd3` or as Linux does: Linux force-D3s NPU 0x7D1D and GNA 0x774C on ARL-H at init and resume "so that they do not block Package C entry".

### Cited Findings
- `-s0ixl12`: "macOS never programs L1 PM Substates; a link whose endpoint is in D3hot then stays in L1 with its clock request asserted, which can hold the package in PC3 (an RPL-H NVMe link: PC3 → PC10, ~1.5 W → ~0.3 W package)". It acts only when the endpoint is in D3hot. `-s0ixclkpm` enables CLKREQ# for links whose endpoint advertises Clock PM ("macOS never enables CLKREQ#"); Linux runs those links with ClockPM+ — [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- In the E16 case, idle NVMe links gave PC2 73–79 %, while a non-idle link gave PC3 99 % — [FINDINGS §13](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- `-s0ixd3` keeps driverless PCI devices in D3hot ("recommended") and skips devices a third-party kext binds to — [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md). ADL/RPL "leave CPU-side functions without a macOS driver (DPTF 00:04.0, GNA 00:08.0, IPU 00:05.0, VMD 00:0e.0, Type-C xHCI / Thunderbolt DMA 00:0d.x…). In D0 they hold the package at PC2 and don't show in the PCH blocker list" — [SETUP](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md)
- Linux ARL-H: `ARL_H_NPU_PCI_DEV` 0x7d1d and `ARL_H_GNA_PCI_DEV` 0x774c are set to D3 by `arl_h_d3_fixup()` in `arl_h_core_init` and `arl_h_resume` — [arl.c](https://raw.githubusercontent.com/torvalds/linux/master/drivers/platform/x86/intel/pmc/arl.c). MTL does the same for GNA 0x7e4c, IPU 0x7d19, VPU 0x7d1d: "Set power state of select devices that do not have drivers to D3" — [mtl.c](https://raw.githubusercontent.com/torvalds/linux/master/drivers/platform/x86/intel/pmc/mtl.c)
- HDA: AppleHDAController leaves `CGCTL` = 0, which blocks `AC_Ring_Osc_OFF` and costs about 0.4–0.6 W. `-s0ixhdapm` default mask `0x00FB09FF` (Linux's; bits 22–23 needed for S0i3). `s0ixhdapg=0` sets HDA power gating for S0i3. "HDA (`HDA_PGD0/3`) and CNVi in `PPFEAR` don't block S0i2.0 (they matter for S0i3.0)" — [FINDINGS §14, §15](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md), [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- ARL-H HDA is "ACE 1.5 (`8086:7728`)". The ThinkBook's ArlDmic stops the stream and powers down the DSP (`HFDSSCS=00000000`) in `setPowerState(0)`, with "零新增阻塞域" (no new blocker domains) — [ThinkBook status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- ISH: PCI D3hot is not enough ("after D0i3 it wedges the ISH SRAM until a cold power-off"). The ISHTP suspend message is what works (`-s0ixishpm`). "Known ISH IDs only (tested: ADL-P 51fc, TGL-LP a0fc)". `s0ixishdelay=240` because some RPL ISH firmware wedges if started under about 240 s after cold boot. On TGL, Linux without the ISH driver still got 96 % S0ix, so the ISH is not a SLP_S0 blocker there, only an S0i3 one — [FINDINGS §8, §15](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md), [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- ThinkBook: NPU and Sensors Hub (ISH) have no macOS driver and are "不作为阻塞项继续投入" (not pursued as blockers), yet it still reaches 99.6 % SLP_S0 — [ThinkBook status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- TCSS: `-s0ixpcidump` lists power state for "the TCSS xHCI and Thunderbolt DMA at 00:0d.x (#7, the E16's 400 ms TCSS wakes)". The X1 Yoga Gen 7 reached PC10 99 % without the `-s0ixtcssd3` (TCSS D3cold) patch — [CHANGELOG 0.6.2, 0.5.11](https://github.com/labrouss/S0ixStandby/blob/main/CHANGELOG.md). On RPL-H, `-s0ixd3` put the Type-C xHCI 00:0d.2 into D3hot as part of the PC2 → PC10 fix — [FINDINGS §19](https://github.com/labrouss/S0ixStandby/blob/main/docs/FINDINGS.md)
- ThinkBook ACPI: `SSDT-GPRW-ThinkBook` blocks XHCI/TXHC/GLAN/HDAS/XDCI/GPE 0x6D instant wake. `SSDT-FIXSHUTDOWN` clears `PC00.XHCI/TXHC` PMEE on S5. `SSDT-PC02-OFF` disables the phantom root bridge PC02 — [ThinkBook acpi/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/acpi/README.md)
- ThinkBook loads NVMeFix ("NVMe power & stability") and does not use `-s0ixl12`/`-s0ixclkpm` in its boot-args — [build_config.py](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/config/build_config.py)
- Ethernet I219 on ARL: the ThinkBook needed a patched IntelMausiEthernet for I219-V (24) 8086:57A1 ("K1 P1 / PLL 0x1D5 / ULP 修复与 S0ix GBE/PSF4 睡眠门控", i.e. K1/PLL/ULP fixes plus S0ix GBE/PSF4 sleep gating) — [ThinkBook patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)

### Inferences
- HP checklist:
  - `-s0ixd3`, for GNA 774C, NPU 7D1D, the TCSS xHCI TXHC 7EC0 if unbound, TBT DMA and IPU. Exception: TXHC is mapped by USBToolBox/UTBMap on the ThinkBook, so a driver may be bound and `-s0ixd3` would skip it.
  - `-s0ixwifipm`.
  - `-s0ixlpssd3` or the VoodooI2C LPSS patch.
  - Then, if PC10 is low with the NVMe link non-idle, `-s0ixl12 -s0ixclkpm`. NVMeFix APST alone does not program L1.2. WD SN5000S is DRAM-less, similar to the E16 drives.
  - `-s0ixhdapm s0ixhdapg=0` only for S0i3 tuning. Whether its CGCTL mask is right for ACE 1.5 (7728) is unverified.
- `-s0ixishpm` probably does not support the ARL-H ISH ID (only 51fc/a0fc listed), so skip it. The ThinkBook shows SLP_S0 is reachable with the ISH unmanaged.
- If the HP's firmware has the ADL/RPL-style DPOF latch, `s0ixfn=0x198` is the test. Unknown whether the ARL IOM behaves like ADL/RPL or like TGL.

### Gaps
- No ARL/MTL-specific report on NVMe L1.2, TCSS D3cold, or Thunderbolt controllers left in D0 under macOS.
- `-s0ixd3`'s handling of ARL IDs (GNA 774C, NPU 7D1D, TXHC 7EC0) is assumed generic (any driverless function), not explicitly confirmed.

## 5. S0ixStandby boot-args for Arrow Lake; CPUID spoof (Ice Lake vs Comet Lake + CpuTopologyRebuild); HWP/CPUFriend impact

### Takeaway
On every platform measured, a Comet Lake spoof capped the core at CC6 and the package at PC2. The Ice Lake spoof (`E5060700`) gives CC7/PC10 on TGL, RPL-U and RPL-H. The ARL-H ThinkBook uses the Ice Lake spoof (mask `FFFFFFFF…`) with CpuTopologyRebuild disabled, and keeps HWP through CPUFriend plus a custom ThinkBookHWPFix kext and SSDT-PLUG-ALT. Its S0ixStandby boot-args are just `-s0ixd3 -s0ixnogpureset -s0ixdbg -s0ixwifipm`.

### Cited Findings
- "XCPM … takes its idle states (the MWAIT hints for core C6/C7/C8/C10) from the table of the CPU model that `Cpuid1Data` says it is … a spoof that only works for booting can cap the core at C6, and then the package can't go past PC6 (often PC2) and SLP_S0 stays 0." Results:
  - Tiger Lake: Ice Lake `0x706E5` gives CC7 99 %/PC10 99 %; Coffee Lake stops at C6.
  - RPL-U: Ice Lake (`E5060700 00008000 …`, mask `FFFFFFFF 0000FF00 …`) gives PC10 99 %; **Comet Lake `0xA0655`: core stops at C6, package PC2 99 %**.
  - RPL-H: Ice Lake gives PC10 99 %, S0i3.0 about 98 %; "with Comet Lake CC6 / PC2 99 %".
  - Check: `Halt window on the boot CPU` must show CC7; `sysctl machdep.xcpm.deep_idle_last_stats`.
  — [SETUP](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md)
- ThinkBook 14 G7+ (285H, ARL-H) `Kernel > Emulate`: `Cpuid1Data E5060700000000000000000000000000`, `Cpuid1Mask FFFFFFFF000000000000000000000000`, `DummyPowerManagement False`. Kexts:
  - CPUFriend 1.3.0 + CPUFriendDataProvider ("HWP EPP 0x68, PB 6, BG 0xC0, LPM 2.8GHz").
  - "ThinkBookHWPFix.kext … per-core Arrow Lake-H XCPM HWP scaling fix".
  - CpuTscSync.
  - "CpuTopologyRebuild.kext … Optional experimental Arrow Lake topology helper" set to **Enabled: False**.
  - ACPI `SSDT-PLUG-ALT` (XCPM via Processor objects) and an `APIC-legacy` table rewriting the x2APIC-only MADT to 16 classic LAPICs.
  — [ThinkBook build_config.py](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/config/build_config.py), [acpi/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/acpi/README.md)
- ThinkBook boot-args: `-v keepsyms=1 debug=0x100 revpatch=sbvmm,cpuname revcpu=1 … -ibtcompatbeta xegfx.nvram_trace=0 xegfx.irqoff_check=0 -xedisp=1 -s0ixd3 -s0ixnogpureset -s0ixdbg -s0ixwifipm xegfx.dyn_psr=1 -cpufbeta`. The kext comment says "S0ixStandby v0.5.15" (it may be stale) — [build_config.py](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/config/build_config.py)
- Boot-arg applicability per S0ixStandby docs:
  - Generic (any Intel LPS0): `-s0ixd3`, `-s0ixwifipm`, `-s0ixl12`, `-s0ixclkpm`, `-s0ixlpssd3`, `-s0ixhdapm`, `-s0ixtpmidle`, `-s0ixpwrbtnwake`, `-s0ixecwake`/`-s0ixecfilter`, `-s0ixacnortc`.
  - Platform-limited: `s0ixltrignore` (TGL/ADL/RPL only), the PMC LTR decode in `-s0ixpcidump` (TGL/ADL/RPL), `-s0ixishpm` (known ISH IDs 51fc/a0fc only), the GPU reset (Gen11/12; `-s0ixnogpureset` used on ARL with XeGfx).
  - On by default: the HPET fix and SOL D3.
  — [BOOT-ARGS](https://github.com/labrouss/S0ixStandby/blob/main/docs/BOOT-ARGS.md)
- Required non-boot-arg setup: `SSDT-DEEPIDLE` (plus `SSDT-PEPFWD` if `PNP0D80` is hidden), `pmset -a hibernatemode 0 standby 0 powernap 0 tcpkeepalive 0`, and `IOPMDeepIdleSupported = Yes` — [README](https://github.com/labrouss/S0ixStandby/blob/main/README.md)
- Display wells: the ADL/RPL fix needed a graphics driver that releases display power wells (DC9) before the package leaves PC2. On ARL-H the ThinkBook uses XeGfx/ArrowWhatever with S0ix-aware patches (`0007` DarkWake WillSleep guard, `0008` DarkWake D3 ioctl gate, `0009` `xegfx.irqoff_check=0` "消除 20 ms 调试定时唤醒", i.e. removes a 20 ms debug timer wake) — [SETUP](https://github.com/labrouss/S0ixStandby/blob/main/docs/SETUP.md), [ThinkBook patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)

### Inferences
- The HP's current Comet Lake `0A0655` spoof very likely caps CC6/PC2 in Deep Idle, by analogy with every RPL measurement. Switching to Ice Lake `E5060700` with mask `FFFFFFFF` is the first fix, as on the ARL-H ThinkBook.
- The ThinkBook shows Ice Lake boots ARL-H with CpuTopologyRebuild off. Whether the HP needs CpuTopologyRebuild depends on its own topology issues and is untested with the Ice Lake spoof.
- HWP/CPUFriend: the ThinkBook keeps CPUFriend plus a custom per-core HWP fix kext under the Ice Lake spoof. CPUFriend data generated for the Comet Lake board/CPU profile may need regenerating. Expect HWP scaling quirks on hybrid ARL cores (the reason ThinkBookHWPFix exists).
- Graphics: if the HP's iGPU driver does not release display wells and gate DC9, PC10 will stay low regardless of PCH fixes.

### Gaps
- No measured CC7/PC10 numbers published for ARL-H with Comet Lake vs Ice Lake spoof. The ThinkBook config shows Ice Lake but no A/B.
- ThinkBookHWPFix source and exact behaviour not reviewed.

## 6. Concrete Meteor/Arrow Lake results

### Takeaway
The only documented ARL-H macOS S0ix success is the ThinkBook 14 G7+ IAH (285H): SLP_S0 99.6 % over 68 h on battery (about 0.59 %/h, about 0.5 W) and 98.9 % over 7 h. It got there with S0ixStandby (`-s0ixd3 -s0ixwifipm`), the Ice Lake spoof, a patched VoodooI2C/VoodooGPIO (GPIO interrupt + LPSS D3), patched I219 and AirportItlwm, S0ix-aware XeGfx patches, and EC-wake ACPI/kext work. Blocker domains still listed (11–13) were tolerated. No Meteor Lake report was found.

### Cited Findings
- 68.08 h lid-closed, on battery: SLP_S0 99.6 % (67.81 h), 100 % → 60 %, about 0.59 %/h, average about 0.5 W. About 65 maintenance dark wakes plus 1 EC wake, all re-slept. Wake 2.516 s. Wi-Fi and BT on — [ThinkBook status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- 7 h overnight (BE200 off, BT off, fingerprint unplugged): SLP_S0 98.90 %, C10 99 %, 0.86 %/h — [status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- Wake chain: `SSDT-ECWAKE-ThinkBook.aml` (ECWK) + `ThinkBookECWake v1.2.2` drains `_Q47` before sleep and waits 25 ms for EC after wake. The kext also "restore BE200 PCIe ASPM L1" — [status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md), [build_config.py](https://raw.githubusercontent.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/main/config/build_config.py)
- Components fixed on the ThinkBook:
  - I219-V (24) GBE/PSF4 gating patch.
  - BE200 AirportItlwm ABI patches.
  - LPSS I2C0 D3 PM.
  - INTC105E GPIO interrupts.
  - Goodix sleep-gating reset.
  - XeGfx DarkWake/D3 guards and the 20 ms timer removal; a 75 s S0ix regression test kept `C10: 99%` with zero new blocker domains after the media-GT1 work.
  - ArlDmic DSP power-down at sleep.
  — [patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md), [status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- Not pursued as blockers (no macOS driver): NPU, Sensors Hub (ISH), IR camera, other driverless chipset devices — [status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- Remaining: "待机耗电仍有优化空间" (standby power can still improve), "继续压降 PMC 阻塞域" (keep reducing PMC blocker domains) — [ThinkBook README](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/README.md)
- S0ixStandby's own platform list has no MTL/ARL entries. Results are on TGL, ADL-P, RPL-U/H/P, with CML/KBL in progress — [README](https://github.com/labrouss/S0ixStandby/blob/main/README.md), [issues](https://github.com/labrouss/S0ixStandby/issues?q=is%3Aissue)

### Inferences
- The HP's architecture (ARL-H, CNVi AX211 instead of PCIe BE200, no I219 mentioned, a different touchpad) means the ThinkBook's I219 and BE200 patches don't apply. Its spoof, `-s0ixd3 -s0ixwifipm`, the GPIO/LPSS VoodooI2C patches, the GPRW/instant-wake ACPI work and the graphics-driver S0ix fixes are the transferable parts.
- Suggested order for the HP:
  1. Ice Lake spoof; confirm CC7.
  2. `-s0ixd3`; confirm PC10.
  3. `-s0ixwifipm`.
  4. LPSS (`-s0ixlpssd3` or the patch) and GPIO-mode touchpad.
  5. If PC10 is still low, `-s0ixl12 -s0ixclkpm`.
  6. Check CSE/PTT.
  7. S0i3 extras (`-s0ixhdapm s0ixhdapg=0`).

### Gaps
- No Meteor Lake macOS S0ix report found. No HP ProBook ARL report found.
- The ThinkBook's per-domain list of the 11–13 remaining blockers is not published in the docs fetched.
