# Touchpad GPIO interrupt mode (SYNA3135 / TPD0) without the boot freeze — 2026-12-15

Nothing here has been installed. Everything was built and tested offline. The steps below are for the
main session or the user, one change per boot, and only touch the **EFI/OCXE** trial profile. The default
EFI/OC is not changed, so booting it is always the way back.

## TL;DR
- **Root cause (proven from code and registers):** the interrupt build that was tried on 12-14 (VoodooGPIO
  `d42abd1c`, which is 733dc80 + the ThinkBook `0001` patch only) never clears the GPI_IE/GPI_IS bits the
  HP firmware leaves set. The live machine shows them. The installed GPIO driver records them at start,
  before it clears them: `BootPreInitIEIS = "c1g1=9/1 c4g1=10/10"`.
  - GPP_D_4 is enabled **and** pending. GPP_E_0 is pending, and GPP_E_0/GPP_E_3 are enabled.
  - IRQ 14 (GPI0, level, active-low) goes live when the first pin registers. The 733dc80
    `InterruptOccurred()` only services *registered* pins, so the unregistered GPP_D_4 bit is never cleared.
  - Result: IRQ 14 stays asserted, an interrupt storm starts exactly at
    "Registering hardware pin 0x4E for GPIO IRQ pin 0x80", and then nothing more prints. That matches photo
    IMG_3401.
- **Fix:** Honor's `0002-voodoogpio-boot-irq-init.patch`. It masks and clears every GPI_IE/GPI_IS at start,
  like Linux `intel_gpio_irq_init_hw()`, and masks stray unregistered bits in the handler. On the Honor
  machine (same Arrow Lake-H, INTC105E) it took the GPI0 rate from 30k/s to 0/s.
  - It is **already installed** on this HP: EFI/OC and EFI/OCXE carry the Honor bundle with VoodooGPIO
    `9d6667dc`. It is unused only because `-vi2c-force-polling` is set.
  - The only GPIO code difference between "froze" and "Honor works" is 0002. Both binaries were rebuilt
    from source and match code byte for byte (see Build).
- So the minimal test needs **no new binary**: drop `-vi2c-force-polling`, and keep the ELAN2513
  touchscreen in polling for the first boot with a per-controller `force-polling` property on I2C1.
- Optional safety net (`--guard`): VoodooGPIO 1.1.1. It is the same Honor code plus lock-free IRQ
  statistics and an opt-in storm guard (`-vgpioguard`). If IRQ 14 ever exceeds 20k interrupts per second,
  the guard masks every pad. You get a dead touchpad and a register snapshot in ioreg instead of a hard
  freeze.

## Proven vs speculative
| Item | Status | Evidence |
|---|---|---|
| HP firmware leaves GPI_IE+GPI_IS set at OS hand-off (GPP_D_4 en+pending, GPP_E_0 pending, GPP_E_0/3 enabled) | **proven** | live `ioreg -r -c VoodooGPIO -l` → `BootPreInitIEIS = "c1g1=9/1 c4g1=10/10"` (community 1 = 0xD20000 GPP_E; community 4 = 0xD50000 GPP_D) |
| 12-14 interrupt build `d42abd1c` = 733dc80 + ThinkBook 0001, no boot IRQ init, no stray masking | **proven** | rebuilt (`SKIP0002=1`): `otool -tV` identical; only 48 bytes differ (LC_UUID 16 B, ad-hoc signature hashes 32 B) |
| Installed Honor VoodooGPIO `9d6667dc` = same + 0002 | **proven** | rebuilt: same 48-byte-only difference, all code/data bytes equal |
| 733dc80 `InterruptOccurred()` never clears unregistered pending bits → level IRQ 14 stays asserted | **proven (source)** | `gpio-733dc80/VoodooGPIO/VoodooGPIOIntel.cpp` InterruptOccurred → `intel_gpio_pin_irq_handler()` registered pins only; `intel_gpio_irq_init()` only called from resume. Same in upstream master fa247b0 (2026-12-04) |
| That storm is what froze the 12-14 ~06:5x boot | **strong inference, not proven** | last line = first pin registration (that is the moment IRQ 14 is enabled), no log persisted; caveat: all five 12-14 freezes were in the c289d5e XeGfx-PM window (freezes 3-5 happened with the polling trackpad), so the interrupt build was **never tested in isolation** |
| Pad/community mapping for INTC105E is correct | **proven** | VoodooGPIOMeteorLakeP table == Linux `pinctrl-meteorlake.c` mtlp (INTC105E → mtlp_soc_data) == HP's own `\_SB.GPCM` table in DSDT (bases 0xD10000..0xD50000, group sizes, PADCFG offsets, ACPI GPIO bases 0x00..0x1A0) |
| RXINV makes the level pad never deassert | **ruled out** | padcfg0 0x80900102 = RXEVCFG level + RXINV + RXSTATE 1 (idle high) = correct for GpioInt(Level, ActiveLow); DSDT flags TPD0 0x0012 (level, active-low, wake), TPL0 0x0002 |
| APIC route (GPIROUTIOXAPIC) vs GPIO driver mode | **ruled out** | `_CRS` returns GpioInt (TPDM = TPLM = 0): GPI0 has `IOInterruptSpecifiers` (IRQ 14) while TPD0/TPL0 have none; macOS never unmasks the pad's IOxAPIC input; Linux leaves the bit too |
| ELAN2513 touchscreen pad as storm source | **not the cause**; isolated anyway | its pin (0x80 = GPP_E_0) was merely the one being registered; step 1 keeps it polling |
| Interrupt mode works with this exact kext stack (VoodooI2C core 9dc47153, VoodooI2CHID 1ba930b0, VoodooGPIO 9d6667dc) on Arrow Lake-H | proven on Honor, **not yet on HP** | Honor component 07 README (2026-12-07: 4,961 1:1 IRQs, GPI0 idle 0/s, Core0 C6 0%→57%) |
| Lower idle power / deeper idle | speculative until measured | polling = a timer reading I2C every few ms; measure with powermetrics before/after |

## Upstream status (cited)
- VoodooGPIO upstream https://github.com/VoodooI2C/VoodooGPIO (cloned 12-15, HEAD fa247b0 2026-12-04):
  - Supports SPT, CNL, ICL, TGL, ADL/RPL (44fc744) and AMD. **No Meteor Lake or Arrow Lake** (no INTC105E/INTC1083).
  - Still no `intel_gpio_irq_init()` call in `start()`. Fixes since 733dc80: 717ab2a "IRQ Improvements"
    (per-pin interrupt type, always clear IS), 7c086e2 "mask GPI_IE before clearing GPI_IS on disable".
    Neither fixes the boot-time stray bits.
- VoodooI2CHID upstream https://github.com/VoodooI2C/VoodooI2CHID (6333241): the interrupt path reads the
  report synchronously in the work loop (`attemptAction(getInputReport)`). IOInterruptEventSource
  auto-disables level sources, so the device's INT is deasserted before the pin is unmasked again.
- INTC105E sources:
  - ThinkBook 14 G7 IAH repo (local `src/ThinkBook-14-G7-IAH-Hackintosh/patches/voodoo-i2c/gpio-intc105e`)
    has the MTL-P table and patch 0001.
  - Honor (change-48/HONOR-MagicBook-Art-14-2025-Hackintosh, local `repo_src/components/07-input-trackpad-keyboard`)
    adds 0002.
- Linux https://github.com/torvalds/linux/blob/master/drivers/pinctrl/intel/pinctrl-meteorlake.c (fetched 12-15):
  - `{ "INTC105E", &mtlp_soc_data }`, PAD_OWN 0xB0, PADCFGLOCK 0x110, HOSTSW_OWN 0x140, GPI_IS 0x200, GPI_IE 0x210.
  - Same group table as VoodooGPIOMeteorLakeP.
  - `pinctrl-intel.c` `intel_gpio_irq_init_hw()` masks everything at probe, which is what 0002 copies.

## What was built
Source is in `source/`. Base: VoodooGPIO 733dc80 (`git archive`). Patches applied in order: Honor
`0001` + `0002` (LF-normalised, identical to ThinkBook 0001), then HP `patches/0003-hp-irq-stats-storm-guard.patch`.
MacKernelSDK is `src/S0ixStandby/MacKernelSDK` 3f75008. Apple clang 21.0.0.

| Build | Command | sha256 (VoodooGPIO binary) |
|---|---|---|
| Honor repro (= installed) | `OUT=<d> bash source/build-gpio.sh` | 62ed58dd… (code == 9d6667dc; differs only in LC_UUID + signature) |
| ThinkBook-only repro (= failed 12-14 build) | `SKIP0002=1 OUT=<d> bash source/build-gpio.sh` | b1abd411… (code == d42abd1c) |
| **HP 1.1.1 guard build (staged)** | `EXTRA=patches/0003-hp-irq-stats-storm-guard.patch VERSION=1.1.1 OUT=<d> bash source/build-gpio.sh` | **4adf87a39771ebe50c04bebfcb82aca3cb457d9188c87bccf84aa0d91e26a06b** |

- Reproducible: two builds in `src/touchpad-irq` and one build from this `source/` dir at another path gave
  the same `4adf87a3`. The same is true for the repro builds.
- Imports: the build checks that every GPIO symbol imported by Honor's VoodooI2C core 9dc47153 is still
  exported (0 missing).
- The new imports are `clock_get_uptime`, `nanoseconds_to_absolutetime`, `PE_parse_boot_argn`,
  `OSData::withBytes` and `__bzero`. Loaded kexts that declare only kpi.iokit/libkern/mach
  (VoodooI2CHID, VoodooInput, USBToolBox, VoodooI2CServices) already import all of them, and VoodooGPIO
  declares the same libraries.
- No new compiler warnings.
- `kexts/VoodooI2C.kext` is the installed OCXE bundle, unchanged except for `PlugIns/VoodooGPIO.kext`:
  the 1.1.1 build plus Honor's Info.plist with only CFBundle(Short)Version set to 1.1.1, ad-hoc signed.

### 0003 (HP) — what it adds
- **Always on, read-only:**
  - `HPGPIOIrqStats` is an OSData of 9 little-endian UInt32 values: total, handled, stray, since_enable,
    max_since_enable, enables, tripped, limit, max_per_window.
  - `verify.sh` decodes it. It gives the IRQ rate without sudo.
  - Counters are written in the primary handler into a buffer allocated in `start()`. The handler does
    not allocate or lock; its only call is `clock_get_uptime`, verified in the disassembly.
- **Opt-in `-vgpioguard`** (optional `vgpioguardlim=N` calls per 100 ms, default 2000 = 20k/s; touchpad
  reports run at about 100–200/s):
  - If exceeded, it writes a snapshot of every non-zero GPI_IE/GPI_IS register into `HPGPIOStormGuard`,
    masks and clears every pad, and stops servicing.
  - `enableInterrupt()` will not unmask after a trip.
  - Without the flag the behaviour is identical to 9d6667dc.

## No SSDT needed
- acpiexec 2016 (DSDT.aml from OCBOOT + the enabled SSDTs + firmware SSDTs) gives:
  - OSYS = 0x7DF, TPDM = TPLM = 0.
  - `TPD0._CRS` = I2cSerialBus(0x2C, 400 kHz, \_SB.PC00.I2C0) + GpioInt(Level, ActiveLow, ExclusiveAndWake, \_SB.GPI0).
  - `TPL0._CRS` = I2cSerialBus(0x10, I2C1) + GpioInt(Level, ActiveLow, Exclusive).
- The pin number is `GNUM(GPDI)` / `GNUM(T0GI)` from GNVS, which only exists at runtime. `verify.sh`
  shows it after boot (`gpioPin`).
- The live machine agrees: there are no `IOInterruptSpecifiers` on TPD0/TPL0, so the GpioInt path is used.

## Install / test — one change per boot, OCXE only
`apply_touchpad_irq.py` is idempotent:
- It refuses unexpected kext hashes and the recovery profiles.
- It backs up `config.plist` to `~/hackintosh/backups/config-OCXE-pre-touchpad-irq-<ts>.plist` and runs ocvalidate.
- It was tested on a temporary copy of EFI/OCXE: every step passed ocvalidate ("No issues found"), and
  `--off` restored a config identical to the live OCXE config and an identical kext.

**Step 1: touchpad in interrupt mode, touchscreen still polling.** Recommended with the guard:
```
python3 -I ~/hackintosh/usb/touchpad-irq-20261215/apply_touchpad_irq.py /Volumes/OCBOOT --variant OCXE --step 1 --guard
```
(Without `--guard` it is a config-only change that uses the installed Honor 9d6667dc.)
Reboot. In F9 pick "OpenCore XeGfx (HP)", or use Boot from EFI file → `EFI\OCXE\OpenCore.efi`.
Don't sleep on this boot; sleep is step 3. Then run `zsh ~/hackintosh/usb/touchpad-irq-20261215/verify.sh 10`
and move a finger on the pad during the first few seconds.

**Step 2: touchscreen in interrupt mode too** (only after step 1 is good):
```
python3 -I ~/hackintosh/usb/touchpad-irq-20261215/apply_touchpad_irq.py /Volumes/OCBOOT --variant OCXE --step 2 --guard
```

**Step 3: sleep/wake on the same config.**
- In GPIO mode DeepIdleInputWake arms the touchpad pin as a wake source.
- Check that a lid-close sleep stays asleep, and that a click or the lid wakes it:
  `pmset -g log | grep -E " (Sleep|Wake|DarkWake) "`.
- If the touchpad causes spurious wakes, add the boot-arg `-diwnotp`.

**Make it default** (after steps 1–3 pass, and after N good boots):
- Run the same command with `--variant OC`.
- Dropping `--guard` (and `-vgpioguard`) later is optional; the stats stay useful.
- Add a dated HP-NOTES line and update the hp-fix-status memory.

## Verification — what "good" looks like
- `verify.sh`:
  - `TPD0 "Interrupt Mode" = "GPIO"`, `gpioIRQ = 8` (level-low), `gpioPin` set.
  - In step 1, TPL0 stays `"Polling"`.
- `RegisteredPinDiag` shows `pin=… hw=… cfg0=…9…102 own=1`.
- `HPGPIOStormGuard = "armed limit=0x7d0"` and `tripped 0`.
- Rates:
  - Idle pad: `total` about 0/s, `stray` not increasing.
  - Moving pad: total ≈ handled ≈ enables ≈ report rate (about 100–200/s).
  - `max_since_enable` stays in single digits.
- Touchpad feels smooth with gestures.
- `top`: kernel_task stays low with an idle pad.
- Optional, with sudo:
  - `sudo powermetrics --samplers interrupts -i 2000 -n 2 | grep -i -E 'GPI0|0x4e'` (about 0/s idle).
  - `sudo dmesg | grep -E 'VoodooGPIO|VoodooI2C|HP diag'`.
- Idle-power claim: `sudo powermetrics --samplers cpu_power -i 5000 -n 3`. Compare C-state residency on an
  OC (polling) boot and an OCXE (IRQ) boot, idle, same AC state.

If it goes wrong:
- **Guard tripped** (touchpad dead, boot fine): send the `HPGPIOStormGuard` string. It lists the
  community/group IE/IS bits that stormed. Then `--off`.
- **Freeze anyway:** hold power, then boot normally. The firmware default is EFI/OC, which is unchanged.
  Then run `--off` on OCXE.

## Rollback
- Immediate: boot the default entry "OpenCore (HP macOS)" (EFI/OC, untouched). OCSAFE/OCGOP via F9 also work.
- Undo OCXE:
  ```
  python3 -I ~/hackintosh/usb/touchpad-irq-20261215/apply_touchpad_irq.py /Volumes/OCBOOT --variant OCXE --off
  ```
  This restores `-vi2c-force-polling`, removes `-vgpioguard` and the I2C1 property, and puts back VoodooGPIO
  9d6667dc from `installed-backup/`. Alternatively copy back the timestamped config backup.

## Follow-ups (not in this stage)
- VoodooI2C master core + the Arrow Lake LPSS D3 port (`usb/arc-xegfx/vi2c`, core 95a5536f) lets I2C0
  power-gate for S0ix. Re-test it as its own boot, only after interrupt mode is proven on Honor's core.
  It was part of the untested 12-14 batch.

## Files
- `apply_touchpad_irq.py`: step 1/2, `--guard`, `--off`.
- `verify.sh`: post-boot check, no sudo.
- `config-snippet.plist`: the exact keys that change.
- `kexts/VoodooI2C.kext`: Honor bundle + VoodooGPIO 1.1.1.
- `installed-backup/VoodooGPIO.kext-honor-9d6667dc`: the installed plugin, used for `--off`.
- `source/`: base, patches, `build-gpio.sh`.
- `SHA256SUMS`.
- Work tree: `~/hackintosh/src/touchpad-irq`. Upstream clones: `~/hackintosh/downloads/vi2c-upstream-20261215`
  and `~/hackintosh/downloads/linux-pinctrl-mtl-20261215`.
