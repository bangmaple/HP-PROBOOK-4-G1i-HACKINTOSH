# battery-health-20261215: SMCBatteryManager 1.3.10d5 (Battery Health + power keys + AlDente charge control)

## "Maximum Capacity" % not shown (12-15 19:10): Apple hides it on Intel in macOS 26.7.3. No kext/SSDT fix exists; no d6 built
- **Root cause (proven, x86_64 slice of `PowerPreferences.appex`):**
  - The BatteryHealthSheet adds the "Maximum Capacity" row only if `viewModel.supportsMaximumCapacity` is true (SwiftUI body at +0x56fe6).
  - That flag is `[PLPowerUtilities supportsSetting:15 forPowerSource:0]` (+0x23fe4).
  - In `_supportsSetting:forPowerSource:` (+0xa045), the x86_64 jump table sends setting 15 to `return NO` with no other check.
  - The arm64e slice sends 15 to the same case as 14 (`return source == AC`).
  - So every Intel Mac on this build hides the row, whatever the battery data. The rule is compiled per architecture.
  - The d3 note below ("no extra gate in the code") was wrong.
- **The value itself is fine:**
  - The pane logs `ncc: 105`, which it clamps to 100.
  - powerd's macOS NCC algorithm (`calculateNominalCapacity`, Apple PowerManagement OSS, pmconfigd/BatteryTimeRemaining.m):
    - It seeds NCC at 104 % × Design − 200 mAh when cycles are ≤ the threshold.
    - It re-learns only from qualified FCC samples, and samples equal to the last FCC are dropped (`FCC_SAMPLE_DROPPED_DUPLICATE`). The HP gauge keeps FCC at a constant 4621, so NCC stays at the seed.
    - The UI value is nccp + 200 mAh reserve % = 100 + 5 = 105.
- **Publishing `NominalChargeCapacity` / `MaximumCapacityPercent` / `BatteryData` would not change what you see:**
  - The x86 AppleSmartBattery command table (`TARGET_OS_OSX_X86`) never reads NominalChargeCapacity.
  - powerd's `checkNominalCapacity` cc-filter can only lower the stored 105 by `kNCCChangeLimit` steps after more cycles.
  - The Settings row is hard-disabled anyway.
  - So d6 was not built. d5 stays current.
- **System Information** (`SPPowerReporter`) shows "Maximum Capacity" only when the IOPS battery dict has `Maximum Capacity Percent`. That key is absent here, and the Settings code path does not depend on it.
- **Only working switch (user-level, optional, reversible): `maxcap-ui-on.sh` / `maxcap-ui-off.sh`.**
  - It uses PowerPreferences' own demo-mode override: `defaults write com.apple.powerlogd BUI_DEMO_MODE -bool true` plus `BUI_DEMO_ENABLED_0_15 -bool true`.
  - **Side effect while on:** PowerPreferences' `setSetting:*` become no-ops (disassembly +0xaab4), so Battery-pane toggles do not apply. BatterySettingsIntentsExtension also reads these keys.
  - It shows **100 %** (powerd's NCC), not 95 % (FCC/Design, which is what AlDente shows).
  - Not tested live (agents may not change user defaults).


## 1.3.10d5 + SSDT-HPBATS v3.3 (12-15 18:xx; d4 + v3.2 booted 18:08 and AlDente showed watts)
- **Adapter rated V/I ("of -0 A / -0 V" in AlDente).**
  - AlDente reads AppleSmartBattery `AppleRawAdapterDetails` Watts/Current/AdapterVoltage (from its strings).
  - Apple's AppleSmartBatteryManager decodes SMC `ACID` (disassembly, BootKC):
    - u64 LE: `[7:0]` family, `[32:8]` serial, `[35:33]` voltage code → table 20000/18500/17500/16500/15000/14000 mV, `[43:36]` legacy watts, `[46:44]` source (≠0 selects the new layout), `[55:48]` current/25 mA.
    - In the new layout, Watts = Current × Voltage.
  - d5 builds that descriptor from the ACWT rating. For 60 W that is 20 V code + 3000 mA, so Watts 60, Current 3000, AdapterVoltage 20000.
  - **Rated watts are real (EC). 20 V / 3 A are ESTIMATED** from the rating (the same estimate as VD0R). Below 27 W only the watts field is set.
- **Charge control (AlDente "Charge Limit", Intel keys).**
  - **Opt-in with boot-arg `-smcbmchg`.** Without it no keys are added and charging is untouched.
  - Keys:
    - `BCLM` [ui8, R/W, 100 = off]
    - `CH0B` / `CH0C` [hex_, R/W, non-zero = inhibit]
  - Writes are stored and a thread_call applies them. The battery poll also re-applies them.
  - Behaviour:
    - Inhibit when SoC ≥ BCLM.
    - Resume at BCLM−3 (hysteresis like the Intel SMC).
    - CH0B/CH0C ≠ 0 force inhibit.
    - BCLM 100 and CH0B = CH0C = 0 return to normal.
  - Mechanism: SSDT-HPBATS v3.3 `BAT0.CHGI`, which calls only HP's own WMI SetBatteryControl (`EC0.SBTC` mode 1 / mode 0).
    It never uses forced discharge (mode 2) and never overrides another HP mode.
  - **Recovery:**
    - At every boot (opted in or not) the kext undoes a leftover HP mode 1 once (CHGI(0) is a no-op unless mode 1 is set). Removing `-smcbmchg` therefore restores normal charging on the next boot.
    - The EC keeps the mode across sleep and shutdown, as HP's own setting would. Before booting Windows, set AlDente back to 100 %; macOS boot resets it anyway.
  - **UNPROVEN on hardware: whether HP mode 1 stops charging on this EC.** The battery is at ~98-100 % today.
    1. Discharge to < 90 % and plug in.
    2. `clang -o /tmp/smcwrite tools/smcwrite.c -framework IOKit`
    3. `sudo /tmp/smcwrite CH0B 02`. Within a few seconds InstantAmperage should drop to about 0 while PDTR still powers the system. `pmset -g batt` should show "AC attached; not charging".
    4. `sudo /tmp/smcwrite CH0B 00` and charging should resume.
    5. Then try AlDente.
    6. If the battery discharges on AC or nothing changes, set CH0B 00 and remove `-smcbmchg`.
  - Not provided: `CH0I` (AlDente "Discharge" = forced discharge on AC). It maps to HP mode 2 (INAC=1); not done for safety.
- **Other AlDente features need no driver change:**
  - Sleep Behavior (Manual Sleep Control, re-enable at 20 % / when unplugged) uses macOS power assertions and IOPS percentage/power-source notifications, which work.
  - "Apps Using Significant Energy" is macOS energy accounting (coalitions). "No Apps" is normal on AC or when idle.
  - Low Power Mode: AlDente only reads/sets the macOS setting. Per the user's rule, nothing here enables it.
- Build: two builds byte-identical, sha256 `3f1d0a7fe521541a74782ebe592a0ff31381c8f7bb1b039e3ca14071006aa083`.
  - New imports: `thread_call_allocate`/`thread_call_enter` (kpi.mach), `OSNumber::withNumber`, `VirtualSMCValue` vtable (the shipped 1.3.9 imports it too).


## 1.3.10d4 + power-path measurement (12-15 17:56, on AC, battery 100 %, 1.3.10d2 + SSDT v3.1 running)
Data is in `measurements-20261215-1756/`. The test was the existing `pl-tools/run_load.sh` (75 s, 16 threads) with 0.5 s sampling (`tools/smcr.c`,
ioreg, `debug.hphwp.status`). The rerun script is `tools/boost_test.sh`. It is read-only and the user runs it.

| | idle | 16-thread load |
|---|---|---|
| RAPL package (iorloop, 1 s) | 18-22 W | p50 31.3, max 35.0 W |
| PSTR (Psys platform) | 21-34 W | p50 45.3, p90 49.8, max 52.7 W |
| Battery (InstantAmperage / B0AC) | 0 mA | +60 mA (charging), never discharging |
| Clocks | – | P 4.08 GHz, E 3.69 GHz (all-core turbo bins) |
| Limit reasons (MSR 0x64F) | – | 0x1100 = MAX_TURBO_LIMIT + ICCMAX/PL4/OTHER, briefly THERMAL; **never PL1/PL2** |

- **Battery assist was not exercised.** A CPU-only load tops out near 50 W platform / 35 W package. The CPU is at its fused all-core turbo
  ratios, not at a power limit, so it cannot use more than the 60 W adapter gives. Raising PL1/PL2/PL4/Psys would not add performance
  for CPU-only work.
  - Extra battery power can only appear when CPU + GPU together exceed about 60 W.
- **Limits in place:**
  - PL1 = PL2 = 1024 W (HWPFix), PL4 127 W (MSR 0x601), Psys PL1/PL2 139/140 W, TjMax 105 °C.
  - HP's adapter-based CPU limit path (`EC12`/`LACW` → `DDPL`/E9A3 tables) is overridden by HWPFix, and nothing lowers PL to the adapter rating.
  - Psys 139/140 W is far above 60 W, so the platform is configured to allow battery-assisted peaks. Whether the HP charger IC really
    does hybrid boost is **unproven**: no load reached 60 W.
  - Nothing was changed and no limit change is staged, because none is needed for CPU load.
  - To test with GPU load: start a GPU benchmark, run `OUT=<dir> zsh tools/boost_test.sh`, and look for PSTR > 60 W with InstantAmperage negative.
- **Battery current resolution:** EC `_BST` present rate (BPR) is the only instant current source. HP's other field BCR is an average,
  and there is no power field. It moves in roughly 60 mA steps and responded about 11 s after load start (EC averaging) and about 1 s after load end.
  B0AC/InstantAmperage follow it, so they are not stuck.
- **d4 accounting change:**
  - PDTR = clamp(PSTR − battery power, 0, rating). Battery power is > 0 when discharging, so a discharge on AC is subtracted, and charge power (< 0) is added.
  - PPBR = real `_BST` battery power, including discharge on AC.
  - Example: system 100 W with the battery giving 40 W → PDTR 60, PPBR +40, PSTR 100.
  - AlDente's battery figure comes from B0AC×B0AV (signed). Its adapter figure comes from VD0R×ID0R = PDTR.
- Build: two builds byte-identical, sha256 `2d091d16188e3a543bbbdd0307c8137bfb521de9752b5a1de451f8e08dee39ac`. No new imports.


## 1.3.10d3 (after the 1.3.10d2 boot at 17:36: Battery Health visible, AlDente watts working)
- **PDTR > 60 W.** PSTR (Psys) is platform draw. With PL1/PL2 unlocked (HWPFix 1024 W) the load can exceed the 60 W adapter; the
  battery then covers the rest (the HP EC's battery current is coarse, so PPBR may not show it).
  - PDTR is now clamped to the adapter rating: `min(PSTR + charge power, rating)`.
  - The rating comes from the new ACPI method `\_SB.AC.ACWT` in SSDT-HPBATS **v3.2** (EC ACPR, which is what HP's `EC12` uses). That method is
    **real** data.
  - PSTR stays the raw Psys system draw. Live sample: PSTR 36-41 W while PCPT (CPU package) was 13-37 W under build load.
- **ACID adapter watts** now also come from ACWT (AdapterDetails Watts), so they are real rather than the dummy 60.
- **New keys `VD0R` / `ID0R`** (flt, V / A) are what AlDente reads for "Power Adapter" (its key list: AC-W ACIN B0AC B0AV ID0R VD0R
  PDTR PSTR PDBR …).
  - **VD0R is ESTIMATED.** The USB-PD contract voltage is not exposed to ACPI/macOS here (UCSI only). The estimate is
    ≥45 W → 20 V, ≥27 W → 15 V, else 9 V, and 20 V if the rating is unknown.
  - ID0R = PDTR / VD0R.
  - AlDente's adapter power = VD0R×ID0R = PDTR.
- **AlDente "SoC 0.0 W": not fixable via SMC.** AlDente's SMC key list has no CPU/SoC power key (no PC0C/PCPC/PHPC). Its "SoC" value
  appears to come from Apple-silicon-only sources, so the Intel package power (PCPT ≈ 10 W from SMCProcessor) cannot feed it.
  - `PDBR` is in AlDente's list, but its meaning is unverified (Stats labels it "Power Delivery Brightness"), so I did not make it up.
- **AlDente "Battery +1.6 W" while full on AC** is real EC data: B0AC = +120 mA (HP's EC reports a small charge/maintenance
  current at 100 %), × 13.1 V.
- **"Maximum Capacity" in System Settings:** no change needed, and no SMC key exists for it.
  - PowerPreferences' `+[PLBatteryUIBackendModel getMaximumCapacity]` reads IOPS "Maximum Capacity Percent". powerd supplies it to
    entitled callers from its NVRAM battery-health store (`com.apple.private.iokit.batterydata`, which PowerPreferences has). It clamps the value to 0..100.
  - The log shows it working: `PowerPreferences: [com.apple.batteryui] ncc: 105` at 17:23 and 17:40, so it displays as 100 %.
  - The value appears in the Battery Health **(i)** details sheet (BatteryHealthSheet: "Maximum Capacity" row, no extra gate in the code). It is not on the main row, same as on real Macs.
  - **Why 100 % rather than 95 %:** powerd's own algorithm, unchanged. With 41 cycles it seeds NCC = FCC + 200 mAh reserve and then adds the reserve
    percent again. NCC only re-learns from FCC changes, and the HP gauge keeps FCC at a constant 4621. AlDente's 95 % is FCC/design.
    Forcing 95 % would mean faking AppleSmartBattery capacities, so I did not.


Status: **staged, not installed.** This is one kext swap, `EFI/{OC,OCXE}/Kexts/SMCBatteryManager.kext`; config.plist stays unchanged.
It **supersedes** `usb/battery-info-20261215/smcbm-cbis-persist` (1.3.10d1) and 1.3.10d2-d4. That patch is included here, so install only this one.

## Why System Settings hides "Battery Health" (proven by disassembly on this macOS 26.7.3)
1. `PowerPreferences.appex` builds its settings model with `+[PLPowerUtilities supportsSetting:forPowerSource:]`.
   - The field `supportsBatteryHealth` comes from setting 14/13 on AC.
   - That setting calls `-[ADMPowerActivityManager supportsVACT]` (SystemAdministration.framework).
2. `supportsVACT` is `IOPMFeatureIsAvailable("VAC-T")`. The string was resolved in-process from the shared cache.
   - powerd logs `VAC-T unsupported` here.
   - IOPMrootDomain "Supported Features" has no VAC-T.
3. Apple's `AppleSmartBatteryManager` (BootKC) publishes VAC-T with `publishFeature("VAC-T")` **only if AppleSMC key `BDVT`
   exists**: getKeyInfo(0x42445654) must succeed (disassembly at ASBM text +0x2428..0x2446).
   - VirtualSMC/SMCBatteryManager 1.3.9 has no `BDVT`.
   - A real MacBookPro16,3 SMC dump (VirtualSMC Docs/SMCDumps) has `BDVT [flag] attr C4 = 00`.
4. Everything else is already fine:
   - powerd's battery-health engine runs. NVRAM `735B3B05-…:battery-health` has Maximum Capacity Percent 105 (4621+200 reserve / 4839), Service State 0, Flags 3.
   - Optimized Battery Charging is active (PowerUIAgent UI state 1, and the model is not on PowerUI's unsupported list).
   - AppleSmartBattery has MaxCapacity/DesignCapacity/CycleCount, PermanentFailureStatus 0 and a serial.

## Changes (patch `smcbm-hp-1.3.10d5.patch`, against acidanthera/VirtualSMC ebea726)
- **CBIS persist** (from 1.3.10d1): CBIS static values survive static refreshes.
- **`BDVT` [flag, R/W/atomic, default 0].** Its presence makes ASBM publish VAC-T, so the Battery Health section and the
  "Manage battery longevity" toggle appear.
  - Writes are only stored. Charging is controlled by the HP EC/BIOS (BIOS Battery Health Manager), so that toggle has **no
    real effect** on this machine. Use the BIOS setting.
  - Disable with boot-arg `-smcbmnovact`.
- **Power keys [`flt `, watts, read-only]** for AlDente/Stats/iStat. Disable with `-smcbmnopwr`.
  - `PPBR` battery power = `_BST` voltage × current. Positive when discharging, negative when charging, 0 when full or idle (Apple convention as in
    the MBP16,3 dump).
  - `PSTR` system power = RAPL **Psys** platform energy counter (MSR 0x64D, read with `rdmsr_carefully` and averaged over
    ≥ 0.5 s). Without Psys it falls back to `PPBR` on battery and 0 on AC (unknown).
  - `PDTR` adapter power = `PSTR` + charging power on AC, 0 on battery (0 on AC without Psys).
  - `-smcbmnopsys` skips the MSR entirely. Psys is enabled only if MSR 0x606/0x64D read without fault at start. A value is used only
    if it lies between 0.3 and 200 W.
  - `PC0C/PCPC/PCPT` (CPU) already come from SMCProcessor; RAPL works on Arrow Lake (PCPT ≈ 10 W seen).
  - `AC-W` stays the existing static value. `ACID` (adapter details) is still the upstream dummy.
- New import: only `_rdmsr_carefully`, which the loaded SMCProcessor already imports. Everything else is unchanged.

## Proven vs speculative
- **Proven:**
  - The gating chain (VAC-T ← BDVT) above, from Apple binaries on this install.
  - Build reproducible: two builds byte-identical. 1.3.10d3 sha256 `5474a0d3d4fbc9b8e9def8941836425f0da46aea8bc5e1c6475aeed9b52f0428` (d2 was `70cc6065…`). No new imports vs d2.
- **Speculative, check with verify.sh after boot:**
  - **VAC-T timing.** VAC-T needs SMCBatteryManager to submit BDVT before ASBM runs its check (key added in `start`, as all its keys are). verify.sh shows whether VAC-T is published.
  - **Does the Battery Health section appear?** The `supportsBatteryHealth` → setting-14 mapping is from code order. Could not take a screenshot here.
  - **Is Psys wired on this HP?** If MSR 0x64D does not tick, PSTR/PDTR fall back as described.
  - **Psys semantics while charging.** If the charger's Psys already includes charge power, PDTR double-counts it. Check: PDTR must stay ≤ 60 W.

## What AlDente/Stats should show after install
- **On battery:**
  - Battery power ≈ PPBR (e.g. 6-15 W).
  - System power: PSTR from Psys, or the same as PPBR without Psys.
  - Adapter: 0 W.
- **On AC, full:**
  - Battery 0 W.
  - System = Adapter = Psys W, or 0 W if Psys is unavailable.
- **On AC, charging:**
  - Battery −charge W.
  - Adapter = system + charge W.
- AlDente's charge-limit control still needs BCLM/CH0B, which are not provided. Use HP BIOS Battery Health Manager.

## Install (user)
These two are coupled but each one is harmless alone. Install them in the same boot, or the SSDT first:
- SSDT-HPBATS v3.3: `bash ~/hackintosh/usb/battery-info-20261215/apply.sh`
- Kext 1.3.10d5: `install.sh` below. Then, only if you want charge control, add boot-arg `-smcbmchg` (a separate change, ideally a later boot, with the test above)

### Kext
`bash install.sh --dry-run`, then `bash install.sh`. It backs both kexts up to `~/hackintosh/backups/smcbm-hp-<ts>/` and runs ocvalidate.
Reboot, then run `zsh verify.sh`. Expected:
- VAC-T is published.
- BDVT=00.
- PSTR/PPBR/PDTR are non-zero as described.
- System Settings → Battery shows "Battery Health: Normal (i)".

## Rollback
- Fast: add `-smcbmnovact` and/or `-smcbmnopwr` to boot-args, which turns the features off one boot at a time.
- Full: `bash rollback.sh ~/hackintosh/backups/smcbm-hp-<ts>`.
- Upstream 1.3.9 is also in `~/hackintosh/repo_src/components/09-power-smc-sensors/active/`.
- Boot failure: press F9 and pick OCGOP/OCSAFE.

## Build
`VERSION=1.3.10d5 bash build-smcbm.sh ~/hackintosh/src/battery-info/VirtualSMC`
- Pins: Lilu 05001c3, MacKernelSDK 3f75008, Apple clang 21.0.0. No Xcode is needed.
