# sleep-audit-20261215: sleep readiness of every device and driver (HP ProBook 4 G1i, Arrow Lake-H 255H)

Nothing is installed. Everything here is staged. It is all read-only audit work plus builds made from copies of the source trees.
Boot audited: **OCXE, 12-15 22:32**. Running: S0ixStandby 0.10.5 (72a961bc), XeGfx core afac5f62, XeGfxAccel 0.1.12
(99923fcc), XeGfxDisplay 0.6.2 (e5800bb8), ForbiddenItlwm awdl36 (ea1b34ae, stage 57), HWPFix 1.1.8, HPECWake 1.1.0,
SMCBatteryManager 1.3.10d5, SMCHPSensors 1.0.1, IntelHybridCores 0.5.1. IntelNPUPoL 0.1.1 is enabled in OCXE but did not load.
The DELL U2419HC is connected on HDMI as an extended desktop. The machine is on AC.

## 1. What the logs show (proven)

* **Every sleep ever logged is short, on AC, and without HDMI.**
  * `pmset -g log` has 7 Deep Idle sleeps, from 12-14 16:08 to 12-15 01:32.
  * The longest lasted **78 s**. Most ended with "Wake from Deep Idle due to ECWK/Lid Open".
  * One was a maintenance DarkWake (12-14 18:01, RTC/Maintenance, 46 s). It went back to sleep cleanly.
  * There are **no** "Failure during sleep", "Wake failure", PM ack timeouts or sleep/wake-failure stackshots. The panic files say "no on disk or sleep/wake failure panic stackshot found".
  * Untested: **no sleep on battery, no sleep with HDMI, no sleep over 78 s, no sleep since S0ixStandby 0.10.5, accel 0.1.12 (async head-5) or ForbiddenItlwm stage 57.**
* **None of the 6 kernel panics is sleep-related.**
  * 12-14 15:42: XeGfx fence timer, fixed.
  * 12-14 19:10: NMI timeout in the HWPFix status sysctl.
  * 12-15 01:24 and 04:51: XeGfx syncobj idr.
  * 12-15 18:22 and 18:23: IntelNPUPoL::logf, OSArray::setObject on a registry property, at boot.
  * The 40 shutdown_stall reports are the WindowServer/GEM close path. They were handled in shutdown-fast-x3 and are not sleep-related.
* **Kernel logs from the old sleeps are gone.** The kernel logs about 5,000 lines a minute, and `log show` keeps only about the last hour. The one record is `~/hackintosh/logs/wake-1214-*` (iogdiagnose after the 12-14 wakes). Run `after-sleep-report.sh` within 10 min of every test wake.
* **Lid with HDMI on AC: the machine will not sleep (clamshell mode).** Right now IOPMrootDomain shows `AppleClamshellCausesSleep = No`, with the DELL online and AC connected. So closing the lid keeps the system awake and turns the panel off. That path has never been exercised on this XeGfx stack (see section 5).
* **AC dark-wake storm (proven).**
  * S0ixStandby reports `Battery full state = stuck: on AC, not charging, 4425/4520, FullyCharged No`.
  * AppleSmartBattery confirms it: 4418/4520, FullyCharged No, IsCharging No, ExternalConnected Yes.
  * powerd therefore schedules `GaugingMitigationActions` wakes 40 to 271 s after each AC sleep (pmset Wake Requests 12-14 17:34 / 18:00 / 18:02).
  * Every one of those wakes is a full GPU resume/suspend, Wi-Fi up/down and EC cycle. That is the hang-prone path (S0ixStandby BATTERY-FULL.md: a TGL framebuffer froze within 15 to 45 min of AC sleep this way).
  * **Fix staged: SSDT-HPBATFULL.**
* **S0ix measurement is blind on Arrow Lake (proven).**
  * S0ixStandby 0.10.5 has no CPU-model entry for 0xC5, so it shows `C-state meter = No`: no PC10, no CC6, no PKG_CST report.
  * It has no PMC map for 0xC5 either, so `SLP_S0 blocker report = unavailable`.
  * Only the LPIT SLP_S0 counter at 0xfe00193c is measured.
  * **Fix staged: S0ixStandby 0.10.5 + ARL C-state meter**, so the next sleeps tell us whether the package reaches PC10.
  * Separately, notes and acpi-opt say the Comet Lake Cpuid1Data spoof caps the package at PC2 in Deep Idle. That would be roughly 1 to 2 W asleep, or 5 to 10 %/h of battery, instead of about 0.3 W. X1 (Ice Lake CPUID) is staged in acpi-opt-20261215. The meter is what proves it either way.
* **Boot-args are at the limit.**
  * This boot's `kern.bootargs` is 1024 bytes and is cut off mid-flag (`-itla`).
  * The config was trimmed at 22:51 to 1013 bytes (OCXE) and 1002 bytes (OC), which takes effect next boot.
  * **None of the fixes below adds a boot-arg.** Don't add one; there are only 10 bytes left.

## 2. Device / driver table

Notes on the "Sleep status" column:
* For a PCI device, D0/D3 is its state while the machine is awake.
* S0ixStandby D3 = on S0ixStandby's list of driverless devices it puts in D3hot.
* "macOS PM" = the driver has power states in the IOPower plane.

| Device / driver | Sleep status | Evidence | Risk | Fix |
|---|---|---|---|---|
| GPU 00:02.0 / XeGfx core (afac5f62) | D3hot on sleep through xg_pm v2 (XeGfxResident under the GPU IOPCIDevice; i915 s2idle prepare → suspend → suspend_late; gate on every xg* call) | `XeGfxPM = attached under the GPU IOPCIDevice`; 12-14: suspend about 300 ms, resume 23 to 563 ms, no wedge | **Med**: `xg_i915_pm_is_suspended()` only becomes 1 after suspend_late. During the whole suspend sequence (about 300 ms), adapter entries (X3 present from the ext FB's 1 s keepalive, cursor, backlight, vblank wait) still touch pipe B registers while i915 turns off pipes and power wells, and for a moment a D3hot BAR | **S2** core bae06ed2 (patch 24): transition flag |
| XeGfxAccel 0.1.12, X3i head-5 async worker (thread_call) | **No sleep handling.** The E2 power note handles only power-off/restart | The source writes PLANE_SURF_1_B (0x7119c) through the accel's own BAR0 map, outside the xg_pm gate | **Med** (HDMI only): a frame still in flight at WillSleep can write MMIO after display power-down or D3 | **S1** accel 0.1.13 cab4c4f4 (patch 23): gate at WillSleep, waits ≤ 500 ms for the worker, reopens at WillPowerOn |
| XeGfxIntelKMSFramebuffer (panel) | PM-registered, 3 states; DidWake handled (fbwake v3) | Verified 12-14 18:00; no WindowServer timeout | Low | none |
| XeGfxExtFramebuffer (DELL) | PM-registered (fbwake path copied); **1 s keepalive IOTimerEventSource never stopped** (present + checkLink) | patch 08 vblTimerAction; core x3_present checks suspended | Low with S2 (without S2: see core row). Hotplug during sleep isn't handled (core has no hotplug, X1 note) | S2; don't unplug HDMI while asleep |
| S0ixStandby 0.10.5 | Platform actions; LPS0 _DSM; HPET fix; D3 for 7 driverless functions; Wi-Fi D3 (`-s0ixwifipm`) | ioreg: DSM masks Intel 0x7f / MS 0x181, LPIT ok | Low (works). Blind meter (see above) | **s0ix-arl-cstate** a882c650 |
| HPECWake 1.1.0 + SSDT-HPECWAKE | EC wake proxy; drains EC queries before sleep; lid/power-button promotion | Cycles/Promotions 0 this boot; worked 12-14/15 | **High: the drain sends RD_EC 0x80 instead of QR_EC 0x84** (section 4) | **HPECWake 1.1.1** |
| CNVi Wi-Fi 00:14.3 / ForbiddenItlwm awdl36 | Device in D3 at sleep (S0ixStandby); driver setPowerStateOff → disableAdapter → iwx_stop; firmware reloaded at wake; AWDL state reset by generation | Sub-agent source review (paths in `forbiddenitlwm/`) | **Med**: no "NIC down" flag. About 10 AWDL timers keep firing through sleep. iwx_stop's `leave_bss` releases the gate for 100 ms while `running` is still true. The RF-kill poll does MMIO on a D3 device. `itlAwStartTimer` posts AW events while off. No firmware command to a powered-off device was found (send_cmd → ENXIO after the generation bump) | `forbiddenitlwm/awdl36-sleep-guard.patch` (**unbuilt**; rebase onto the current stage before building) |
| Bluetooth (USB HS10) / IntelBluetoothFirmware + BlueToolFixup | Apple USB PM; Magic Trackpad 2 (BT HID) can DarkWake → FullWake | pmset 12-14 16:05: three DarkWake→FullWake "HID Activity" right after sleep | Low-Med (spurious full wakes if the trackpad is touched or moved) | Turn the Magic Trackpad off for the 30 min test |
| NVMe 01:00.0 (15b7:5036) / IONVMeController + NVMeFix | Apple PM (D3 + APST); ASPM L1.2 on | PCIe L1SS ctl1 0x40780007 | Low | (acpi-opt S1/C4 for deeper link PM: separate) |
| Realtek LAN 02:00.0 / RTL8111 3.0.4 | Driver PM state 1 (on/off); **ASPM forced off** (`disableASPM=Yes`, `pci-aspm-default=0` on RP05 and the NIC); acpi-wake-type 2 | ioreg | Low for hangs, **Med for power**: with a cable plugged in the link stays up. No L1 means the PCH can't reach SLP_S0 | Unplug Ethernet for the battery test (acpi-opt C5 = ASPM, separate) |
| HDA 00:1f.3 / VoodooHDA 3.7.0 (AllowMSI=false) + ArlDmic | Driver states 0/1; S0ixStandby has no `-s0ixhdapm` | ioreg | Low hang risk; audio may block S0i3 (S0ixStandby README) | none now (no boot-arg room) |
| I2C 00:15.0/00:15.1 / VoodooI2C (polling), touchpad + touchscreen | Driver states; LPSS D3 context restore ported 12-14; polling stops in sleep (CPUs halted) | ioreg power plane | Low; polling can't wake the machine (keyboard/lid wake only) | none |
| xHCI 00:14.0 + TCSS xHCI 00:0d.0 / AppleUSBXHCIPCI (USBToolBox map) | Apple PM | ports in D3 (state 2/3) | Low | none |
| Webcam (HP 5MP UVC on HS05), fingerprint (ELAN ARM-M4 on HS04, no macOS driver) | Apple USB PM, PowerOverrideOn | ioreg | Low | none |
| SD reader | **not present** (no RTS5xxx on PCI/USB) | PCI list | n/a | n/a |
| GNA 00:08.0, NPU 00:0b.0, DTT 00:04.0, PMT 00:0a.0, HECI 00:16.0, UART 00:1e.0, SPI 00:1e.2 | No driver; **D3hot by S0ixStandby** (D3 devices list) | ioreg `D3 devices` | Low | none |
| IntelNPUPoL 0.1.1 (OCXE, inert) | Not loaded this boot (VPU0 has no driver) | kextstat | Low while inert; when active it binds 00:0b.0, and S0ixStandby then no longer D3s it | see sensors section |
| 00:14.2 shared SRAM, 00:1f.5 SPI flash, 00:1f.4 SMBus, 00:00.0 host bridge | No driver, D0 (must stay) | | Low | none |
| SMC sensors (SMCHPSensors, SMCBatteryManager, SMCSuperIO), HWPFix, IntelHybridCores, DeepIdleInputWake | see section 4 | | | |
| Lid (`\_SB.LID`, no _PRW) / EC GPE 0x6E | Lid wake through HPECWake proxy ECWK; S0ixStandby EC wake off (correct: one owner) | `EC wake = off`, `EC GPE now = enabled` | Low | none |
| Power settings | `sleep 0` (no idle sleep), lid sleep enabled, hibernatemode 0, standby 0, powernap 0, tcpkeepalive 0 | `pmset -g` | Battery: no standby/hibernate, so a long sleep at PC2 drains the battery to empty (no safety net) | test 30 min first; hibernation-20261215 is the long-term fallback |

## 3. Per-driver code review (sleep/wake handling)

### XeGfx core (proven from source, `src/shutdown-fast-merge/core-build/NvGfx-shutdown-x3-rev1`)

* `xg_pm.cpp`: the gate is lock-free while open. `xg_pm_close(3000)` drains xg* calls. Suspend only runs between kIOMessageSystemWillSleep and power-on. This is correct.
* `xg_i915_pm.c`: `xg_pm_suspended = 1` is set only after `suspend_late`. `xg_display_hook.c` uses `xg_i915_pm_is_suspended()` as the guard in every adapter entry: x3_present, x3_set_mode, x3_wait_vblank, kms_set_mode, backlight, set_plane, cursor_image and cursor_move. That leaves a window of about 300 ms (the suspend duration measured 12-14) where those run against a display being torn down.
* The ext FB's 1 s keepalive (`vblTimerAction → present("keepalive") → xg_x3_present → intel_de_read/write 0x7119c`) hits that window on about 1 sleep in 3, but only with HDMI.
* **S2 (patch 24)**: `xg_pm_transition` is set at the first suspend step and cleared on success or failure. `is_suspended()` returns `suspended || transition`. All adapter entries are outside i915's suspend path (checked: no caller inside it), so i915 itself is unaffected.

### XeGfxAccel 0.1.12 (proven, `src/extdisp-extend/accel-x3j-build/tree`, rebuilds 99923fcc exactly)

* `nvX3AsyncRun` is a thread_call. `nvX3CopyOne` waits for the GPU through the gated core calls (these fail with NotReady while suspended). But the final `gDispMmio[0x7119c/4] = cur` write goes through the accel's own BAR0 mapping, which has no gate.
* `nvXeE2PowerNote` handles only WillPowerOff/WillRestart.
* WindowServer stops presenting when the display sleeps, before system sleep. So the risk is limited to a frame still in flight at the moment of sleep. With lid close that is about 1 to 2 s after display off, so the risk is low, but nonzero.
* **S1 (patch 23)**: WillSleep sets `gXeSysSleep` and waits up to 500 ms for the worker. `nvX3CopyOne` and the PLANE_SURF write skip while it is set. WillPowerOn/HasPoweredOn reopen it. The new counters are in `sysctl debug.xegfxaccel_x3` ("sleep skips N wait N us"), and the log has "iop: system sleep -- head-5 worker gated".
* The E2 head-4 flip worker is not changed. The panel has no frames in flight after display sleep, and its PLANE_SURF write is on the same BAR. Revisit only if a wake shows a garbled panel.

### S0ixStandby 0.10.5 (proven, upstream tag 10e6f15 cloned to `downloads/s0ixstandby-src-0105-*`)

* `cstateSupport()` has no 0xC5/0xC6 entry, so cstateMask is 0. There is also no PMC IP map for 0xC5. Arrow Lake's PMC (SoC-M die) uses a different layout from TGL/ADL, so a blocker map is a separate research item (Linux `pmc/arl.c`).
* MSRs are read with raw `rdmsr`. A missing MSR raises #GP and panics, including inside the Deep Idle halt (`readHalt`).
* **s0ix-arl-cstate patch**: model 0xC5/0xC6 reads PC2 0x60D, PC6 0x3F9 and PC10 0x632.
  * PC10 0x632 is LPIT's own FFixedHW residency descriptor on this machine (S0ixStandby "Recent log": `LPIT desc ... space 127 ... addr 0x632`), so it exists.
  * PC2 and PC6 are read by XCPM/IOReport every boot (touchpad-idle report).
  * PC8, PC9 and core C7 are **not** read (unverified on ARL); CC7 is reported as 0.
  * The patch reads every one of those MSRs **once at boot** (property `ARL C-state probe`). A missing MSR therefore panics at boot, which you recover from by picking the other OpenCore profile, and never inside a sleep.

### ForbiddenItlwm awdl36, HWPFix, HPECWake, SMC*, IntelHybridCores, IntelNPUPoL

See sections 2 and 4. The ForbiddenItlwm review is in `forbiddenitlwm/`, and the sensors review is in `sensors/`.

## 4. Sensors / EC across sleep

These findings come from a source review by a sub-agent. The two proven problems were checked again by hand.
The artifacts are in `sensors/` (`SHA256SUMS` there).

**What the EC log shows:** 3 lines of `EC OBF=1 poll timed out` in the last 3 h, at 21:28, 21:40 and 22:33. Each was 14 to 27 s after a boot, and none was in a sleep. There is no sleep data yet for this boot.

| Kext | Sleep handling (source) | EC / MSR / MMIO in the transition | Risk | Fix |
|---|---|---|---|---|
| **HPECWake 1.1.0** | Platform sleep/quiesce/wake actions. The pre-sleep drain waits up to 300 ms. After an EC dark wake it evaluates `_LID` at 80, 230 and 380 ms | **Proven bug:** the drain sends `kEcCmdQuery = 0x80`, which is ACPI **RD_EC**. QR_EC is **0x84**. The installed binary disassembles to `movb $-0x80,%al; outb %al,$0x66`. The bug came with the ThinkBookECWake code. With SCI_EVT pending, the EC then waits for an address byte, the drain times out without consuming the query, and the EC is left mid-command right before S0ix and on wake. A likely contributor to spurious wakes and to the "OBF poll timed out" after wake (speculative) | **High** | **HPECWake 1.1.1** `sensors/HPECWake.kext` (108eac75; the base source rebuilds the installed 834c3124 exactly; the only code change is `0x80 → 0x84` (checked in the disassembly) plus the version strings; built twice, identical). Patch: `sensors/hpecwake-1.1.1-full.patch`. Check `LastPreSleepQueries` / `LastPreTimedOut` in `ioreg -c HPECWake` after a sleep |
| **SMCSuperIO 1.3.9** (Generic EC fan, FAN=3561) | `setPowerState` only forwards. **The 500 ms timer is never stopped** | Raw port I/O on 0x62/0x66 with **no lock shared with AppleACPIEC**. `sendECCommand` reads and discards port 0x62 while OBF=1, so it can steal AppleACPIEC's byte. That matches "EC OBF=1 poll timed out". It keeps running into the sleep transition and on every dark wake | **High** (mechanism proven; cause of the logged timeouts not measured) | 1) The existing `compat-audit-20261215/ec-obf-ab` test: drop the SMCSuperIO fan properties for one boot. That is the real fix if the timeouts stop. 2) `sensors/smcsuperio-stop-timer-on-sleep.patch` (unbuilt; stops the timer at power state 0). 3) Later: fan RPM through `\_TZ.GFRM` (AppleACPIEC, ECMX) in SMCHPSensors |
| SMCBatteryManager 1.3.10d5 | `sleep()` disables the timer; `wake()` runs `checkDevices()` synchronously on the PM thread | Every wake, dark wakes included: `_BST`/`CBSS`/`_PSR`/`ACWT` EC reads (under ECMX, through AppleACPIEC) | Low-Med (a slow EC delays the wake ack) | Optional: defer `wake()` to a thread_call. SSDT-HPBATFULL (fix A) removes most AC dark wakes, and so most of this traffic |
| HWPFix 1.1.8 | No PM. 30 s PL enforcer, 5 s DC PL4 | MSR 0x610/0x601 + MCHBAR+0x59A0/0x59B0 (uncore, never D3); the 00:04.0 BAR is skipped while it is in D3 | Low. Side note: MSR 0x610 PL2 err=4 is rewritten every 30 s forever (harmless) | Optional: latch err=4 |
| SMCHPSensors 1.0.1 | No PM. 1 s timer | `rdmsr_carefully` 0x64D/0x198 + a sysctl read; **no EC** | Low | Optional: stop the timer at sleep |
| IntelHybridCores 0.5.1 | No PM. 5 s registry tick | No runtime MSR writes (`hcpl1` is not set) | Low | none |
| IntelNPUPoL 0.1.1 | Inert (no `npupol`). The logf panics of 18:22/18:23 were 0.1.0; fixed in the installed 0.1.1 | If enabled: `setPowerState(0)` can block for the length of bootWork; `fBootCall` is not cancelled at sleep | none now / **Med if enabled** | Before enabling it: cancel the boot call at sleep, and don't block |
| DeepIdleInputWake 1.1.1 | Sleep/PIC hooks | 8042 port I/O (≤ 20 ms); `_LID` only on a key wake | Low | none |
| ArlDmic 1.0.0 | `setPowerState(0)` stops capture, powers down the DSP, unmaps | A user-client call from arldmicd in the sleep window could bring HDA back to D0 (speculative) | Low | Optional: refuse commands at state 0 |
| SMCLightSensor | 1 s poll | `_ALI` is a constant (SSDT-ALS0); no EC | Low | none |

## 5. External display (X3 path) and clamshell

* **Sleep with HDMI on battery (lid closes → real sleep)**
  * i915's suspend turns pipe B off and resume restores it, as on Linux.
  * The ext FB keepalive re-presents within 1 s of wake (`present("keepalive")`), and `nativePowerState` posts DidWake.
  * The risks are the two races above (S1/S2).
  * **Not tested.** The first test is in the checklist.
* **Lid close with HDMI on AC (clamshell)**
  * The system stays awake (`AppleClamshellCausesSleep = No`). WindowServer is expected to take the internal panel offline and move everything to the DELL.
  * This path is unexercised. The DELL's head 5 copies are async and do not depend on head 4, so the DELL should keep working.
  * The panel FB goes through a WillPowerOff/DidPowerOff transition (fbwake v3 code). With the lid closed, the panel backlight must be off.
  * Risk: medium, speculative. The worst case is that WindowServer stalls while the panel is taken offline. Recovery is to open the lid, or to unplug HDMI.
  * Test it separately (checklist T5). It is not a sleep path.
* **Hotplug**
  * The installed core has no HDMI hotplug: "X1: no hotplug: the external display must be connected at boot". The staged core-x3k adds it.
  * Plugging HDMI in while asleep is not detected after wake.
  * Unplugging HDMI while asleep leaves a stale extended desktop until reboot. A pipe B restore into an empty port is harmless for i915, but WindowServer still sees the DELL.
* **HDMI audio**: not enabled in this core. Nothing to suspend.

## 6. Staged fixes (none installed)

| # | Item | Files | sha256 (binary) | Proven / speculative | Install (one per boot) | Rollback |
|---|---|---|---|---|---|---|
| A | **SSDT-HPBATFULL**: Darwin-only `\_SB.BAT0.BTST` shadow (same no-rename trick as HPBATS BTIX). Idle and ≥ 97 % of last-full → report last-full, so FullyCharged=Yes and no 4-min AC dark wakes. No extra EC access (uses HP's cached `\_SB.NBTE`) | `ssdt-hpbatfull/` (.dsl, .aml, acpiexec mock tests) | see SHA256SUMS | Cause proven (pmset + ioreg); the SSDT is tested offline in acpiexec 20160930 with a mock (idle 4418→4520, charging and 66 % unchanged, non-Darwin passthrough) and loads with the real DSDT + HPBATS without conflicts. Not tested on hardware | `bash install-sleep-audit.sh batfull OCXE`, reboot; then `batfull OC` | `bash install-sleep-audit.sh batfull-off OCXE` (or OC picker → OC profile) |
| B | **S0ixStandby 0.10.5 + ARL C-state meter** (patch 01) | `s0ix-arl-cstate/` | a882c650… (baseline built from the same source and toolchain: d26d5628; the release binary 72a961bc is a different toolchain) | Code proven; that MSRs 0x60D/0x3F9/0x632 exist is strong but indirect evidence. The boot probe turns a wrong guess into a boot panic, not a sleep panic | `bash install-sleep-audit.sh s0ix OCXE`, reboot; check `ARL C-state probe = ok`; then `s0ix OC` | `s0ix-back OCXE`; if it panics at boot, choose the OC profile at the picker, then `s0ix-back OCXE` |
| C | **XeGfxAccel 0.1.13 (S1)** head-5 sleep gate (patch 23 on 0.1.12) | `xegfxaccel-sleepgate/` | cab4c4f4… (rebuilt twice, identical; the unmodified tree rebuilds the installed 99923fcc; undefined symbols unchanged) | Race proven from source; never seen on hardware | `sudo bash install-sleep-audit.sh accel`, reboot | `sudo bash install-sleep-audit.sh accel-back`, reboot |
| D | **XeGfx core bae06ed2 (S2)** = afac5f62 + patch 24 (`xg_pm_transition`) | `xegfx-core-pmtransition/` | bae06ed2… (rebuilt twice, identical; the copy rebuilds afac5f62 exactly; markers checked) | Race proven from source; never seen on hardware | `sudo bash install-sleep-audit.sh core`, reboot (uses arc-xegfx/install-video-system.sh core; never `--off`) | `sudo bash install-sleep-audit.sh core-back` (afac5f62 from shutdown-fast-x3), reboot |
| E | ForbiddenItlwm sleep guard (`itlHalDown`) | `forbiddenitlwm/awdl36-sleep-guard.patch` | **not built** | Source review; risk medium, nothing seen on hardware | Build on top of whichever AWDL stage is current (it applies to the awdl36 tree), then install with awdl-stage.sh | previous stage |
| F | **HPECWake 1.1.1** (QR_EC 0x84 in the pre-sleep/wake drain) | `sensors/HPECWake.kext`, `hpecwake-1.1.1-full.patch` | 108eac75… (rebuilt twice; the base rebuilds 834c3124) | Bug proven (source + installed disassembly); the effect on spurious wakes / EC timeouts is speculative | `bash install-sleep-audit.sh ecwake OCXE`, reboot, then `ecwake OC` | `ecwake-back OCXE` |
| G | SMCSuperIO raw EC polling | existing `usb/compat-audit-20261215/ec-obf-ab` (A/B: remove the fan props); `sensors/smcsuperio-stop-timer-on-sleep.patch` (unbuilt) | n/a | Mechanism proven, cause not measured | per ec-obf-ab README | per ec-obf-ab README |

Notes:
* Patch 24 is a single-file change, `gpu/xkpi/src/i915/xg_i915_pm.c`. If core-x3k (hotplug) or the hdmi-audio core gets installed instead of afac5f62, rebase patch 24 onto that core rather than installing D.
* The same applies to patch 23 and any accel newer than 0.1.12.
* **Install order:**
  1. A, then a 30-min AC sleep (it removes most AC dark wakes and lowers the risk of every other test).
  2. F (HPECWake 1.1.1).
  3. B.
  4. G (ec-obf-ab).
  5. C, then D. Do these before the HDMI sleep tests (T5/T7).
  6. E with the next AWDL stage.
* Every step validates the config with ocvalidate. The scripts also back up the configs to `~/hackintosh/backups/sleep-audit-20261215/` and the previous kexts to `/var/db/hp-xegfx-sleep-audit`.

## 7. Test checklist (the user runs it; one item per session; `zsh ~/hackintosh/usb/sleep-audit-20261215/after-sleep-report.sh <label>` within 10 min of every wake)

Before each test, check `pmset -g assertions`. A caffeinate or "PreventUserIdleSystemSleep" assertion does not block lid sleep, but `sleep 0` means only the lid or the Apple menu puts the machine to sleep. Turn off the Magic Trackpad (BT HID wakes).

| Test | Setup | Pass |
|---|---|---|
| T1 lid 2 min, AC, no HDMI | unplug HDMI before the lid | pmset: `Entering Sleep` → `Wake from Deep Idle due to ECWK/Lid Open`; XeGfxPM count +1, rc 0, wedged 0x0; desktop live; Wi-Fi rejoins (ITLInfraPerf ok rising) |
| T2 lid 30+ min, AC, no HDMI | after A | without A: GaugingMitigation dark wakes every ~4 min, each with XeGfxPM count +1. With A: `FullyCharged = Yes`, at most ~1 dark wake per hour; no hang |
| T3 lid 2 min, battery, no HDMI | unplug AC and Ethernet | same as T1; after B: `Last C-state percent` shows PC10 > 0 (if PC2 only, it's the CPUID spoof → acpi-opt X1) |
| T4 lid 30+ min, battery | note battery % before and after | drain %/h = Δ% ÷ hours; target < 2 %/h (ThinkBook 285H: 0.59 %/h). > 5 %/h = package stuck at PC2 |
| T5 HDMI on battery, lid 2 min | after C+D | sleeps; on wake the DELL shows the desktop within ~2 s; `debug.xegfxaccel_x3` "sleep skips" may be > 0, "STILL BUSY" must not appear |
| T6 HDMI on AC, lid close (clamshell) | not a sleep: lid closed 1 min, then open | the system stays awake, the panel turns off, the DELL keeps working (or becomes main), and the panel comes back on lid open. If the DELL freezes: open the lid, or unplug HDMI |
| T7 HDMI on AC, Apple menu → Sleep (lid open) | after C+D | sleeps and wakes with both displays |

Commands for reading the results by hand:
```
pmset -g log | awk '$4 ~ /^(Sleep|Wake|DarkWake)$/' | tail -10
ioreg -rw0 -c S0ixStandby -d1 | grep -E '"(Sleep count|Last residency us|Last TSC ticks|Last C-state percent|ARL C-state probe|Battery full state)"'
bash ~/hackintosh/downloads/s0ixstandby-src-0105-*/macos/s0ix-status.sh     # upstream read-only status script (SLP_S0 %, C-states)
ioreg -rw0 -c XeGfxResident -d1 | grep XeGfxPM ; sysctl -n debug.xegfxaccel_x3 debug.hpecwake.status
ioreg -rn AppleSmartBattery -w0 | grep -E '"(FullyCharged|IsCharging|CurrentCapacity|MaxCapacity)"'
```
If a wake hangs with a black screen, hold the power button. After reboot, run `after-sleep-report.sh hang`. powerd's pmset log survives the reboot; the kernel log usually does not.

## Files
* `README.md` (this file), `SHA256SUMS`, `install-sleep-audit.sh`, `after-sleep-report.sh`
* `s0ix-arl-cstate/`: patch 01, `S0ixStandby.kext`, plus a baseline build for comparison
* `xegfxaccel-sleepgate/`: patch 23, `XeGfxAccel.kext` 0.1.13
* `xegfx-core-pmtransition/`: patch 24, `XeGfx.kext`
* `ssdt-hpbatfull/`: `.dsl`, `.aml`, acpiexec test sources
* `forbiddenitlwm/`: `awdl36-sleep-guard.patch` (unbuilt)
* `sensors/`: HPECWake 1.1.1 kext + patches, SMCSuperIO timer patch (unbuilt)
* Source copies: `~/hackintosh/src/sleep-audit-{s0ix,accel,core,itlwm,sensors,hpecwake}`
