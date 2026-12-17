# s0ix-blockers-20261216: which device is behind each Arrow Lake SoC blocker, and the fixes to try

Nothing here is installed. OCXE only, one change per boot. Machine: HP ProBook 4 G1i, Core Ultra 7 255H (ARL-H, SoC PMC = Meteor Lake SoC-M map), S0ixStandby 0.10.50 54446824 (HP patches 01-05, `-s0ixidleoff`), ICL spoof, acpi-split SSDTs.

## Evidence used

* S0ixStandby `ARL last sleep` (sleep #10, 21:45-21:48 lid sleep on battery, BT on): `SoC raw at halt` decoded against Linux `mtl_socm_*` maps (`tools/arl-req-decode.py`). Same blocker set as the 21:10 sleep (BT off) and the 16:3x CML baseline.
* `PCIe link PM at sleep` (`-s0ixpcidump`), `D3 devices`, `PMC LTR at halt`, `TPM CRB`, ioreg USB tree.
* Firmware ACPI (acpi-dump/dsl: DSDT, ssdt10 PLT_RTD3, ssdt27 CNVi).
* Upstream S0ixStandby docs/FINDINGS.md §8, §10, §14-§19 (TGL/ADL/RPL measurements; see Sources).
* Limit: the SoC PMC requirement masks were never read (`SSRAM 00:14.2 skipped (cmd 0x0)`: macOS leaves Memory Space off on the driverless SSRAM function), and the IOE PMC (display, Type-C) was not found for the same reason. So "NO" means "status bit 0", not "required". Patch 06 fixes that.

## Blocker -> device -> fix (ranked)

| # | Blocker at halt | Device / IP on this machine | Proven / speculative | Fix staged | Kill switch |
|---|---|---|---|---|---|
| 1 | **SoC CPU_C10 NO** (package never in C10; PC2/PC6/PC10 0 % in every halt, all 16 cores CC6/CC7 96-99 %) | CPU / uncore side, not a PCH device. `vnn_misc` also shows `IOE_COND_MET_S02I2_0/1/2_REQ_STS` = 0: the IOE die (display, Type-C) is not ready either. Candidates: iGPU 00:02.0 is **D0 at the sleep action** (S0ixStandby) although `XeGfxPM` says i915 suspend ran to suspend_late rc 0 (which should leave D3hot + DC9); IOE PMC unread | Proven: the bits. Speculative: the display/IOE cause | Diagnostic only: patch 06 + `-s0ixssramen` exposes the IOE PMC (`DISP_VNN`, `TCSS_PG`, `IOE CPU_C10`) and the requirement masks. The fix itself belongs to XeGfx (hand-off below) | remove `-s0ixssramen` |
| 2 | **SPB_PG NO** (+ `SPB_D3_STS` 0, `PMC LTR SOUTHPORT_B` 66 us) and **SoC PCIE_DEEP_PM NO** | PCIe controller B = root port **RP05**, shown as 00:1c.0 (device id 8086:773c = RP index 5; acpi-opt C5 also found the NIC on RP05) -> **Realtek RTL8168 LAN 02:00.0**. At sleep: NIC D3hot, link ASPM off, **L1 PM Substates off on both ends**, LTR off. The NVMe link (00:06.0) already has L1.2, SPA/SPC/SPD are gated | Proven: device mapping and link state. Speculative: that L1.2 alone clears SPB_PG (the RTL8111 driver's `disableASPM=true` may also leave the NIC's internal CLKREQ# enable off) | **`-s0ixl12`** (existing S0ixStandby feature: PCI-PM L1.2 on RP05<->NIC only while the NIC is in D3hot, Linux `aspm_calc_l12_info` values, restored at wake; RP05 link is eligible: both ends advertise PCI-PM L1.2, NIC has CLKREQ# on). If still NO: acpi-opt **C5** (RealtekRTL8111 `disableASPM` false, already staged in usb/acpi-opt-20261215). Last resort: **`s0ixltrignore=0x2`** (bit 1 = SOUTHPORT_B, sleep only, restored at wake) | `del -s0ixl12`; C5 rollback; `del s0ixltrignore=0x2` |
| 3 | **USB2_PLL_OFF NO** | xHCI is gated and in D3 at the halt (XHCI_PG/D3 ok), so no USB2 port owner except the **CNVi Bluetooth core** (8087:0033 on USB2 port 7). Camera (port 4) and fingerprint ELAN (port 3) sit behind the gated xHCI | Speculative. Upstream §16: an AX211 BT left in ROM bootloader mode holds USB2_PLL; here the firmware is loaded (AirPods A2DP works). Turning the radio off did not clear it | None yet. Patch 06 tells whether it is required for S0i2.0 at all. If it is: next experiment = BT RF-kill (`\_SB.BTRK(0)`) across the halt, not staged (BT re-enumerates on wake) | - |
| 4 | **CNVI_PG NO, CNVI_V1P05 NO** (CNVI_D3 ok) | CNVi 00:14.3 AX211 Wi-Fi (D3 at sleep via `-s0ixwifipm`, ForbiddenItlwm stops the firmware) + the BT core above. CNVi `_PS3` only calls `S023`, which is **empty** in this BIOS; `WRST`/`BTRT` `_ON`/`_OFF` are empty: there is no ACPI lever | Upstream measured: CNVi PG is **not required for S0i2.0** on TGL/ADL/RPL (Linux reaches S0ix with CNVI on; RPL-H and ADL-P reach S0i2.0 with CNVI still listed). Not proven for ARL | None (no ACPI lever exists). Patch 06 shows whether ARL requires it | - |
| 5 | **CSE_D3 NO** | CSME. Its siblings KVMCC/USBR0/PTIO/CLINK/PMT/SMT/SMS D3 bits are 0 too, while **CSE_PG and CSE_VNN are met** (CSME power gated). HECI 00:16.0 is already D3 (`-s0ixd3`); there is no AMT SOL 00:16.3; `TPM CRB`: control area 0 = no PTT CRB, so `-s0ixtpmidle` has nothing to release | Likely not a blocker: the same pattern (D3_STS 0 with PG met) shows on SPC, which is gated and not in use | None | - |

Also at 0 but expected while the package is not in C10: fabric/sideband (PSF*, SBR*, PMC_PGD0, FUSE*, NPK), PLL/oscillator off bits. They follow CPU_C10.

Not blockers at this halt: XHCI, LPSS (I2C 00:15.0/15.1 D3; touchpad/touchscreen IRQ mode), ACE audio, ISH, GNA, SPA/SPC/SPD, USB3 PLL, LTR (`PLT_GREATER` ok, `LTR_IGNORE` 0).

## What is staged

| File | sha256 | What |
|---|---|---|
| `S0ixStandby.kext` | `7f2168f5f5598be327f3826752800fb85c7843d32f1e5d35673fcc6248947c35` | 0.10.50 54446824 + **patch 06**. Two clean builds identical; the patch on a fresh copy of src/kext-audit/S0ixStandby gives the same sha; the unmodified copy rebuilds 54446824 (gate). `nm -u` imports unchanged. Version string unchanged (0.10.50): identify by sha and `HP patches` "... 06 SSRAM 00:14.2 MSE ..." |
| `06-s0ixstandby-ssram-mse.patch` | SHA256SUMS | `patch -p1` in a copy of src/kext-audit/S0ixStandby, then `make`. Source copy: ~/hackintosh/src/s0ix-blockers/tree |
| `install-s0ix-blockers.sh` | SHA256SUMS | `status`, `kext`, `add <arg>`, `del <arg>`, `rollback`. OCXE only. Backs up config + kext, checks sha256, keeps boot-args < 1000 bytes (now 668), runs ocvalidate. Tested on a scratch copy of the OCXE EFI: kext -> add x3 -> del -> rollback gives the original boot-args string and 54446824, "No issues found" each step |
| `tools/arl-req-decode.py` (+ `S0ixArlTables.h`) | SHA256SUMS | read-only: decodes `SoC raw at halt`; with patch 06 it prints only the **required** bits that were not met, per enabled substate. `--selftest` passes |

Patch 06 (S0ixArl.cpp only, opt-in `-s0ixssramen`): in the one-time ARL setup (30 s after start), if 00:14.2 has Memory Space off, a valid 64-bit memory BAR and is in D0, set Command.MSE, read the SSRAM header, the requirement telemetry and the IOE PMC location, then write the original Command back. This is what Linux does (`pcim_enable_device` before reading the SSRAM, `intel_pmc_core` `pmc_core_ssram_init`). Nothing is written to the PMC. New ioreg data when it works: `ARL SoC LPM requirements`, `ARL IOE LPM requirements`, and the IOE entries in `ARL key status` (`TCSS_PG`, `DISP_VNN`, `IOE CPU_C10`, `TBT/TMU_PLL_OFF`).

## Install (one change per boot, OCXE)

Run from `~/hackintosh/usb/s0ix-blockers-20261216`. Before each step: `bash install-s0ix-blockers.sh status`.

1. Diagnostic (no sleep behaviour change): `bash install-s0ix-blockers.sh kext` then `bash install-s0ix-blockers.sh add -s0ixssramen`. Reboot OCXE. Check:
   `ioreg -r -c S0ixStandby -w0 -d1 | grep -E 'HP patches|"ARL PMC"'` must show `MSE on for setup` and `requirements ok (GUID ...)` and an `IOE PMC 0x...` part. Then run the test below and `python3 -I tools/arl-req-decode.py`.
2. LAN link: `bash install-s0ix-blockers.sh add -s0ixl12`. Reboot. Check `ioreg ... | grep 'PCI-PM L1.2'`: `(sleep)` must say `00:1c.0 -> 02:00.0 10ec:8168: armed`, and after a sleep `last sleep` must list it. Expect `SPB_PG ok` and `PCIE_DEEP_PM ok` in `Key status at halt`. Check Ethernet still works after wake (plug in, ping the router).
3. Only if SPB_PG is still NO: acpi-opt C5 (`cd ~/hackintosh/usb/acpi-opt-20261215`, see its README for the C5 command, profile and risk) with `-s0ixl12` kept.
4. Only if step 1 shows SOUTHPORT_B LTR among required-and-unmet items, or SPB still blocks after 2-3: `bash install-s0ix-blockers.sh add s0ixltrignore=0x2`.

## Test procedure (each step)

1. Cool machine, on battery, Ethernet cable out, lid open, idle 15 min (let Spotlight/backup settle).
2. `zsh ~/hackintosh/usb/s0ix-hint-20261216/sleep-cores.sh before`
3. Close the lid for 20+ min. Wake, log in.
4. Within 10 min (kernel log keeps ~1 h): `zsh ~/hackintosh/usb/s0ix-hint-20261216/sleep-cores.sh after` and `zsh ~/hackintosh/usb/s0ix-plan-20261216/s0ix-report.sh`
5. `python3 -I ~/hackintosh/usb/s0ix-blockers-20261216/tools/arl-req-decode.py > ~/hackintosh/usb/s0ix-blockers-20261216/results/$(date +%Y%m%d-%H%M)-decode.txt`
6. Record: battery mAh before/after (`ioreg -rn AppleSmartBattery | grep -E '"(AppleRawCurrentCapacity|CurrentCapacity)"'`), `Key status at halt`, `Substate residency this sleep`, PC2/PC6/PC10.

Success = `Substate residency` S0i2.x > 0 ms, or at least the targeted bit turning `ok`. Drain target: well under the ~8 W now.

## Rollback

* One flag: `bash install-s0ix-blockers.sh del <arg>` then reboot.
* Everything: `bash install-s0ix-blockers.sh rollback` (kext back to 54446824 from the backup or from usb/kext-audit-20261216, all three args removed), reboot. Or boot the OC profile (unchanged).

## Hand-off (not fixable from S0ixStandby)

* **CPU_C10 / package PC0** is the main blocker; even with every PCH bit met, S0i2 needs package C10. Next owner: XeGfx. Check why 00:02.0 reads D0 at the IOPlatformSleepAction after `XeGfxPM suspend rc 0 step 3` (linuxkpi `pci_set_power_state(D3hot)` may not reach PMCSR on macOS, or IOPCIFamily puts it back), and whether i915's `intel_display_power_suspend_late` reached DC9 on this display version. Patch 06's IOE `DISP_VNN` / `IOE CPU_C10` bits will show whether the display die is the holder.
* Questions for the user (not acted on): do you need the fingerprint reader (ELAN 04f3:0ca3) and the Ethernet port? If the Ethernet port is never used, disabling RP05 in the BIOS (if HP offers it) is the bluntest test for SPB/PCIE_DEEP_PM.

## Sources (untrusted web/docs, cited)

* Linux `drivers/platform/x86/intel/pmc/mtl.c` / `arl.c` (maps, SSRAM, requirement telemetry): https://github.com/torvalds/linux/tree/master/drivers/platform/x86/intel/pmc
* Linux `drivers/pci/pcie/aspm.c` `aspm_calc_l12_info` (L1.2 values used by `-s0ixl12`).
* labrouss/S0ixStandby docs/FINDINGS.md §8 (CNVi not required), §14 (HPET/SOL), §16 (BT bootloader holds USB2 PLL), §17 (`-s0ixl12` cleared SPC on RPL-U), §18 (PTT), §19 (driverless CPU functions cap PC2); docs/BOOT-ARGS.md (local copy: ~/hackintosh/src/S0ixStandby/docs).
* vikenzo196/S0ixSleep (origin of the L1.2-in-sleep design): https://github.com/vikenzo196/S0ixSleep

## Round 2 (2026-12-17, sleep #16 with patch 06 + `-s0ixssramen` + `-s0ixl12`, `-s0ixidleoff` removed)

The requirement masks were read for both PMCs (`requirements ok`, SoC GUID 0x2625030, IOE GUID 0x5077612, 3 modes each). `tools/arl-req-decode.py` (now SoC + IOE) lists **only required-and-unmet** bits; saved in `results/20261217-0010-decode-sleep16.txt`.

**Not required in any enabled substate (S0i2.0/2.1/2.2), so not blockers:** CNVI_PG, CNVI_V1P05, CSE_D3, USB2_PLL_OFF, PCIE_DEEP_PM, TCSS_PG, IOE USB_DEVICE_ATTACHED. Stop working on these.

**Required and unmet** (device-tied first; the fabric/PLL/AON/PSF/SBR/D2D/EA/PM_SYNC bits follow package C10 and are not separate fixes):

| Rank | Required bit (PMC) | Device | Status / fix |
|---|---|---|---|
| 1 | `CPU_C10_REQ_STS` (SoC + IOE), `IOE_COND_MET_S02I2_x` (SoC) | package / iGPU | iGPU 00:02.0 still D0 at sleep (XeGfx agent). Only fix that moves everything else |
| 2 | `TMU_PLL_OFF_STS` (IOE) | Type-C subsystem: TCSS never enters **D3cold** on macOS. Firmware TcssSsdt: `TXHC._PR0/_PR3 = \_SB.PC00.D3C`; `D3C._OFF` -> `TCOF` -> IOM `TD3C = 1`. Linux gets there through TXHC D3hot + `_PR3` off; macOS never turns ACPI power resources off. TDM0/TDM1/TRPx (USB4 DMA, tunnel ports) are absent from the macOS namespace (`_STA` 0), so the HP `_DSM` fn 5 never writes DPOF (the ADL/RPL PC2-latch of upstream FINDINGS §13 does not apply) | **patch 07 `-s0ixtcssd3`** (new kext 7447c5b7): at the sleep action, only if 00:0d.0 is in D3hot and has no USB device, evaluate `D3C._OFF`; after the `_DSM` exit at wake, `D3C._ON`. Speculative; risk: Type-C xHCI context is lost in D3cold, so USB-C ports may not work after wake until reboot (Apple's xHCI driver is expected to reinitialize, unverified). Test with nothing plugged into USB-C, then plug a USB-C device/charger after wake. Status: `TCSS D3cold`, `TCSS D3cold last sleep` in ioreg |
| 3 | `SPB_PGD0_PG_STS` (SoC) | RP05 + Realtek RTL8168. `PCI-PM L1.2 last sleep`: **1 link set** (RP05 ctl1 0x412b9601, NIC 0x412b0011, both PCI-PM L1.2 on), but SPB still not gated. Most likely cause: RealtekRTL8111 `disableASPM=true` clears the NIC's own CLKREQ#/ASPM enables (Config2/Config5), so the link can't enter L1.2 | next: **acpi-opt C5** (`disableASPM` false) with `-s0ixl12` kept. If still NO: `s0ixltrignore=0x2` is unlikely to help (LTR bits are met); remaining test is BIOS LAN disable |
| 4 | `USB3_PLL_OFF_STS`, `MPFPW1/2/3_PLL_OFF_STS` (SoC) | ModPHY PLLs (PCIe/USB3 lanes). They were **off** in the 21:10/21:48 halts and are **on** in sleep #16; that halt snapshot shows almost every clock on (`clocksource 0x00000008`), so it may be a less-settled snapshot. Changed since: `-s0ixl12` added, `-s0ixidleoff` removed | A/B: one sleep with `-s0ixl12` removed. If the PLLs go back off, L1.2 on the RP05 lane keeps the ModPHY PLL on and C5 is required with it |

Install for this round (OCXE, one per boot): `bash install-s0ix-blockers.sh kext` (7447c5b7, accepts 7f2168f5 installed) -> reboot, same behaviour -> `add -s0ixtcssd3` -> reboot, test. C5 separately afterwards. Rollback unchanged (`del -s0ixtcssd3` or `rollback`, which now also removes `-s0ixtcssd3`).

Build: `06-07-s0ixstandby-ssram-tcss.patch` (`patch -p1` in a copy of src/kext-audit/S0ixStandby; adds S0ixTcss.cpp) -> 7447c5b7aecf89aa…, two clean builds and the fresh-copy patch build identical. New imports: `OSMetaClassBase::metaCast`, `gIOACPIPlane` only. Previous 06-only kext kept in `prev-06/`. Installer tested on a scratch OCXE copy (7f2168f5 -> kext -> add/del -s0ixtcssd3 -> rollback to 54446824, ocvalidate clean).

## Round 3 (2026-12-17): TCSS D3cold without the firmware's D3C (patch 08 + SSDT-TCSSD3)

Hardware result of patch 07 (boot 00:25): `TCSS D3cold = 00:0d.0: no ACPI D3C power resource`. Why:
* In INTEL TcssSsdt (acpi-dump ssdt18) `PowerResource (D3C)`, `TCON`/`TCOF` and `TXHC._PR0/_PR3` sit inside `If (TRTD)`. `TRTD` is a byte in SA NVS (`SANV`, DSDT line ~8631, next to `IOMB`): FSP's TCSS RTD3 policy. With TRTD = 0 the BIOS did not build D3C (Windows doesn't get it either). This HP BIOS shows no TCSS/Type-C RTD3 option that we know of. Patch 08's `TCSQ` reports the live TRTD bit, so the next boot confirms it.
* `ACPI removed by USBToolBox = Yes` on the TXHC ACPI node only unlinks it for the USB driver; the namespace is untouched.
* The IOM register is defined in the same table **outside** `If (TRTD)`: `OperationRegion (IOMR, SystemMemory, IOMB, 0x100)`, offset 0x40 bit 15 `TD3C` (D3cold request), bit 16 `TACK`, bit 17 `DPOF`.

Fix staged (two parts, both opt-in):
* `ssdt/SSDT-TCSSD3.aml` (HPHACK TCSSD3, iasl 20160930, 887 B; also 0 errors/0 warnings with modern iasl): three helpers under `\_SB.PEPD`, each returns 0xFF and does nothing unless `_OSI ("Darwin")`, and nothing calls them except S0ixStandby: `TCSQ` (read-only status), `TCSO (n)` (firmware `D3C._OFF` when D3C exists; with n = 1 the same `TD3C = 1` write directly; refuses if a TXHC/TDM0/TDM1 `SD3C` veto is set or IOMB = 0), `TCSN` (firmware `D3C._ON`, or `TD3C = 0` and wait up to 100 ms for `TACK = 0`, exactly `TCON`).
* S0ixStandby **a69c53c7** (patches 06-08; 08 replaces 07's namespace lookup): with `-s0ixtcssd3` it calls `TCSO` at the sleep action only if 00:0d.0 is in D3hot and no USB device is below the Type-C xHCI, and `TCSN` at the wake action right after the `_DSM` exit. Without `-s0ixtcssiom` it only uses a firmware D3C (none here), so step 1 is diagnostic. ioreg: `TCSS D3cold`, `TCSS D3cold last sleep`.

Offline verification (`results/20261217-tcssd3-acpiexec.txt`): firmware DSDT + all 29 firmware SSDTs + SSDT-TCSSD3, ACPICA 20260930 acpiexec, `osi install Darwin` for the macOS case:
| NVS model | TCSQ | TCSO 0 | TCSO 1 | TCSQ after | TCSN | TCSQ after |
|---|---|---|---|---|---|---|
| TRTD 0, IOMB set (this machine) | 0x09 | 0xF0 (refused) | 0x02 | 0x19 (TD3C 1) | 0x02 | 0x09 |
| TRTD 1, IOMB set (firmware D3C present) | 0x0F | 0x01 (D3C._OFF) | 0x01 | 0x1F | 0x01 (D3C._ON) | 0x0F |
| TRTD 0, IOMB 0 | 0x01 | 0xF0 | 0xF2 | 0x01 | 0xF2 | 0x01 |
| no Darwin (Windows model) | 0xFF | - | 0xFF | - | 0xFF | - |
The TRTD = 1 row shows the direct write and the firmware's TCOF set the same bit. The ACPICA 2016 model can't load the pristine firmware DSDT on its own (known, acpi-split README), so the 2016 check is the 2016 iasl compile of the shipped AML.

Install (OCXE, one per boot; the installer refuses `-s0ixtcssd3`/`-s0ixtcssiom` until the kext and the SSDT are in place):
1. `bash install-s0ix-blockers.sh kext` + `bash install-s0ix-blockers.sh ssdt` (+ `-s0ixtcssd3` is already in the boot-args from patch 07). Reboot. Check `ioreg -r -c S0ixStandby -w0 -d1 | grep 'TCSS D3cold'`: expect `TCSQ 0x09: Darwin, TRTD 0, firmware D3C absent, IOMB set, TD3C 0, TACK 0, DPOF 0`. Nothing is written in this step.
2. `bash install-s0ix-blockers.sh add -s0ixtcssiom`. Reboot. Nothing plugged into USB-C. Lid sleep test. Expect `TCSS D3cold last sleep: sleep: D3cold requested (TCSO 0x2, TCSQ 0x19); wake: TCSN 0x2, TCSQ 0x09`, and IOE `TMU_PLL_OFF` met in `tools/arl-req-decode.py`.
3. After wake: plug a USB-C device, the charger, then the LG monitor (DP alt mode) into the USB-C port. All must work.

Kill switches: `del -s0ixtcssiom` (back to diagnostic only), `del -s0ixtcssd3`, `ssdt-off`, `rollback` (kext 54446824, SSDT removed, kit boot-args removed; `xegfxpcipm` and other boot-args untouched).

Risks (speculative, untested on hardware):
* BIOS TRTD = 0 may mean FSP did not enable IOM D3cold. Then the IOM ignores `TD3C` (harmless, `TMU_PLL_OFF` stays 0), or `TACK` never clears at wake (`TCSN 0x82`).
* In D3cold the Type-C xHCI loses its state. Apple's xHCI driver must reinitialize it after wake; USB-C data ports may stay dead until reboot.
* An LG/USB-C monitor (DP alt mode through the IOM) or a USB-C dock attached during sleep: the TXHC guard only sees USB devices, not DP alt mode. Unplug it for the test. Keep `-s0ixtcssiom` off when sleeping with the monitor attached until step 3 is proven.
* The SSDT methods run only when S0ixStandby calls them, and only on Darwin. Windows/Linux via OC see three unused methods.

Build: `06-08-s0ixstandby-ssram-tcss.patch` on a fresh copy of src/kext-audit/S0ixStandby -> a69c53c7…, two clean builds identical; new import vs 0.10.50: `OSMetaClassBase::metaCast` only. 07 build kept in `prev-07/`. Installer tested on a scratch OCXE copy (kext 7447c5b7 -> kext -> ssdt -> add/del -> rollback; ACPI/Add list identical to the start, ocvalidate clean each step).
