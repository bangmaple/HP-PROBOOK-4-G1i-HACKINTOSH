# Touchpad IRQ re-validation + idle-power blockers (2026-12-15, boot 22:32 OCXE). Staged only, nothing installed.

## Measured state (22:40-22:47, AC, uptime 8-14 min, DELL on HDMI, RustDesk running; NOT a clean idle)
| what | value | source |
|---|---|---|
| profile / CPUID | OCXE, `machdep.cpu.signature` 656981 = Comet Lake spoof 55060A00 (X1 not installed) | nvram boot-path, sysctl |
| touchpad TPD0 / touchscreen TPL0 | both `Interrupt Mode = Polling` (`-vi2c-force-polling`) | ioreg VoodooI2CDeviceNub |
| package | 10.5-14.5 W, c0any 90-100 %, PC2 0.3-7 %, PC6/8/10 = 0, GT asleep (act 400, gtc0 1-4 %) | iorloop (IOReport) |
| CPU wakeups | kernel_task ~1730 idle wakeups/s; HWPFix hook 1900-3250 calls/s (same signal); RustDesk 167-175/s; WindowServer ~20/s | top deltas, debug.hphwp.status |
| device IRQs | CNVW (Wi-Fi) 267-450/s, GFX0 100-173/s, SMC ~50/s, NVMe ~40-65/s, XHCI 1-8/s, EC0 4/s; I2C0/I2C1 none listed | iorirq (IOReport) |
| PCIe | NVMe link RP09 00:06.0 <-> 01:00.0 (15b7:5036): **ASPM L1 + L1.2 already enabled**, LTR on, APST = Yes. LAN RP05 <-> RTL8168: ASPM off (driver-forced). Driverless 04.0/08.0/0a.0/0b.0/16.0/1e.0/1e.2 in D3hot | S0ixStandby -s0ixpcidump, ioreg |
| boot-args | NVRAM 1070 B but the kernel keeps 1023 B: `-itlawdlfilterwin -itlawdlfilterroc itlawdlboost=160` are silently dropped now; the OCXE config.plist (1086 B) will also drop `-itlawdlfilterkeep` next boot | nvram vs kern.bootargs |

## A. Touchpad
- **Now:** polling. VoodooI2CHID polls each device from a timer: 5 ms (200 Hz) until that device has ever been
  touched, then 2 ms while active and 50 ms + IOSleep(1) when idle (upstream VoodooI2CHIDDevice.cpp
  simulateInterrupt). The never-touched touchscreen therefore costs ~200 timer wakeups + I2C transfers per second
  forever, the touchpad ~20/s idle and 500/s while moving. All of this runs in kernel_task on cpu0
  (cpu0 is the only core at 33 % C0 / 4.2 GHz while the others sit at 1-8 %).
  Exact cost: `sudo zsh touchpad/poll-cost-dtrace.sh` (untested here, needs root).
- **Staged IRQ fix (usb/touchpad-irq-20261215) re-validated, still right:**
  - installed kexts unchanged on OC and OCXE: VoodooGPIO 9d6667dc (Honor, with the 0002 boot IRQ init),
    VoodooI2C 9dc47153, VoodooI2CHID 1ba930b0 = what that package expects.
  - firmware-left GPIO bits unchanged: `BootPreInitIEIS = "c1g1=9/1 c4g1=10/10"` (same as the analysis).
  - current DSDT.aml (now with acpi-errfix E1/E2 edits) re-disassembled: `\_SB.PC00.I2C0.TPD0._CRS` still returns
    I2C + `GpioInt(Level, ActiveLow, ExclusiveAndWake, \_SB.GPI0)` when TPDM == 0; TPL0 same with TPLM. The SSDTs added
    since (LPSSD3, ECREG, GPEMLC, HPFNKEYS, HPBATS) do not touch I2C0/I2C1/GPI0/TPD0/TPL0. No SSDT needed.
  - **Bug found in its installer:** `apply_touchpad_irq.py --guard` appends `-vgpioguard` at the END of boot-args,
    past the kernel's 1023-byte limit, so the storm guard would never have been armed. Fixed in
    `touchpad/apply_touchpad_irq_v2.py`: it inserts `-vgpioguard` right after `keepsyms=1`, prints which tokens the
    kernel loses before/after, and refuses to write if the guard would be cut. Otherwise identical (same hashes,
    same backups, same `--off`). Tested on a scratch copy of EFI/OCXE: step 1 + guard passes ocvalidate
    ("No issues found"); `--off` gives a byte-identical config.plist and VoodooI2C.kext.

### Install (you, OCXE only, one change per boot; EFI/OC stays the fallback)
Script (recommended):
```
python3 -I ~/hackintosh/usb/touchpad-idle-20261215/touchpad/apply_touchpad_irq_v2.py /Volumes/OCBOOT --variant OCXE --step 1 --guard
```
Same edit by hand in `EFI/OCXE/config.plist` (back it up first):
1. NVRAM > Add > `7C436110-AB2A-4BBB-A880-FE41995C9F82` > `boot-args`: delete the token `-vi2c-force-polling`;
   insert `-vgpioguard` right after `keepsyms=1` (NOT at the end). `boot-args` must stay in NVRAM > Delete (it is).
2. DeviceProperties > Add: new key `PciRoot(0x0)/Pci(0x15,0x1)` (I2C1, touchscreen) with `force-polling` = Data `01000000`.
3. Replace the folder `EFI/OCXE/Kexts/VoodooI2C.kext/Contents/PlugIns/VoodooGPIO.kext` with
   `touchpad/kexts/VoodooI2C.kext/Contents/PlugIns/VoodooGPIO.kext` (1.1.1, binary sha256 4adf87a3...). Kernel > Add unchanged.
4. `~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/OCXE/config.plist`.
Boot "OpenCore XeGfx (HP)". Don't sleep this boot.

Step 2 (after step 1 is good): `... --step 2 --guard` = remove the `PciRoot(0x0)/Pci(0x15,0x1)` DeviceProperties
entry (touchscreen also IRQ). This is the step that removes the ~200 Hz touchscreen poll.
Step 3: lid sleep/wake on the same config (`pmset -g log | grep -E " (Sleep|Wake|DarkWake) "`); spurious touchpad wakes -> add `-diwnotp`.
Make default: same command with `--variant OC` after several good boots.

### Test
- `zsh ~/hackintosh/usb/touchpad-idle-20261215/touchpad/verify.sh 10` (touch the pad in the first seconds):
  TPD0 `Interrupt Mode = GPIO`, `HPGPIOStormGuard = armed`, idle `total` ~0/s, moving ~100-200/s, `tripped 0`.
- `zsh ~/hackintosh/usb/touchpad-idle-20261215/idle/idle-measure.sh 20`: compare kernel_task wakeups/s,
  HWPFix calls/s and cpu0 C0 (`/Applications/CoreMonitor.app/Contents/MacOS/CoreMonitor --dump`) with the table above.

### Rollback
- Freeze/boot problem: power off, boot the default entry (EFI/OC, untouched).
- `python3 -I ~/hackintosh/usb/touchpad-idle-20261215/touchpad/apply_touchpad_irq_v2.py /Volumes/OCBOOT --variant OCXE --off`
  (restores `-vi2c-force-polling`, removes `-vgpioguard` and the I2C1 property, puts back VoodooGPIO 9d6667dc), or copy
  back `~/hackintosh/backups/config-OCXE-pre-touchpad-irq-<ts>.plist` + `touchpad/installed-backup/VoodooGPIO.kext-honor-9d6667dc`.

## B. Idle power: what blocks package C-states (ranked)
1. **Wakeup rate (proven, dominant awake blocker):** ~1700+ kernel wakeups/s + ~500 device IRQ/s keep some core in C0
   90-100 % of the time (c0any), so the package rarely reaches even PC2. Attributable without root: VoodooI2C
   polling (~220/s timers, item A), Wi-Fi/AWDL (CNVW 267-450 IRQ/s plus ForbiddenItlwm timers; boot-args carry
   ~10 diagnostic/log flags), two display pipes (GFX0 100-170/s), RustDesk 170/s (user-level, plus screen capture),
   SMC ~50/s (sensor pollers: iStat Menus, CoreMonitor, S0ixStandbyApp at ~5 % CPU). For the kernel timer split run the
   `sudo powermetrics` line that `idle-measure.sh` prints.
2. **Display engine with no DMC/DC states and no PSR (strong expectation, not measured here):** PC8/PC10 while the
   screen is on need DC5/DC6 (+PSR); XeGfx runs without DMC. Not fixable in ACPI. XeGfx owner.
3. **CPUID spoof Comet Lake (X1)**, staged in `usb/acpi-opt-20261215` (`bash install.sh X1`, or by hand:
   Kernel > Emulate > Cpuid1Data `E5060700000000000000000000000000`, Cpuid1Mask unchanged). Proven elsewhere for
   s2idle (PC2 -> PC10 in Deep Idle on RPL); awake gain on ARL speculative while (1) and (2) remain. Install alone,
   OCXE first, after A. Verify: `sysctl -n machdep.cpu.signature` = 460517, re-run `usb/cpu-freq/pl-tools/run_load.sh`
   (CpuTopologyRebuild/IntelHybridCores/HWPFix were tuned with the CML spoof). Rollback: put back `55060A00...`.
4. **LAN ASPM (C5)**, staged in acpi-opt (`install.sh C5`: RealtekRTL8111 Info.plist `disableASPM` -> false). Only
   helps with no Ethernet cable (an active 1 GbE link never idles anyway). Medium risk (some RTL8168 revisions stall).
5. **NVMe ASPM (C4): do NOT install, obsolete.** The pcidump shows L1 + L1.2 already enabled on both ends by the
   firmware, LTR on, NVMeFix APST = Yes. No ASPM/L1SS SSDT is needed: the only link without ASPM is the LAN, and the
   Realtek driver itself forces it off (an SSDT cannot override that; C5 does).
6. **Device D3:** nothing left. Every driverless function is already D3hot (C3 SSDT-LPSSD3 + S0ixStandby -s0ixd3);
   00:14.2 SRAM / 00:1f.5 SPI flash must stay D0. GNA/NPU/DTT D3 confirmed (HWPFix EXTRA line). PKG_CST_CONFIG limit = PC10 (not limiting).
7. **GPU:** RC6 works (GT asleep at idle). Floor 1800 MHz on AC and battery is set by `/usr/local/bin/xegfx-hp-tune.sh`
   on purpose (UI smoothness); a lower battery floor would only save power while the GT is busy.
8. **Fan / EC A/B (`usb/compat-audit-20261215/ec-obf-ab`):** still valid as a diagnostic (1 EC OBF timeout 13 s after this
   boot, 13 in 3 days). It is about EC reliability, not idle power. Independent of everything here.

Suggested order (one per boot): A step 1 -> A step 2 -> (quit RustDesk etc., measure) -> X1 -> C5 (optional).
Expected gain: A removes ~200-500 wakeups/s and the cpu0 polling load; Honor's same-chip result was Core0 C6 0 % -> 57 %.
Package-watt gain is speculative (estimate 0.3-1 W) until the Wi-Fi/display wakeups are also reduced; measure with
`idle-measure.sh` before/after on the same AC state, same apps, cable plugged or not.

## Files
- `touchpad/apply_touchpad_irq_v2.py` (fixed installer), `touchpad/kexts/` (VoodooI2C bundle with VoodooGPIO 1.1.1),
  `touchpad/installed-backup/` (Honor 9d6667dc for `--off`), `touchpad/verify.sh`, `touchpad/config-snippet.plist`
  (copied from usb/touchpad-irq-20261215; see its README for the root cause and source/build of 4adf87a3),
  `touchpad/poll-cost-dtrace.sh` (sudo, measures polling cost).
- `idle/idle-measure.sh`: no-sudo idle snapshot (boot-args truncation, I2C mode, phantom display, package C-states,
  IRQ sources, wakeups, PCIe link PM).
- `SHA256SUMS`.
