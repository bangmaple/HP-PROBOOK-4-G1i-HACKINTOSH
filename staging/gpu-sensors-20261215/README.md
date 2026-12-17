# gpu-sensors-20261215: GPU and SMC sensors for iStat Menus

**Current stage: GS2 + SMCHPSensors (staged, not installed).** GS1 (0.1.2) is documented further down; it is history now, because the installed accel is extdisp-extend's 0.1.3 `10eb6f93` (= GS1 + X3b).

| file | sha256 | what |
|---|---|---|
| `accel-gs2/XeGfxAccel.kext` | `2bd8eb473805b2f2bc9fed84e4841c98e0b0c86d4db907ba9ba2a1636cb87914` (0.1.4) | 0.1 `d035794a` + patches 09 + 10 + 11 (= 0.1.3 `10eb6f93`) + **12** |
| `patches/12-xegfxaccel-gs2-memory-idleclock.patch` | SHA256SUMS | GS2: GPU memory keys + idle Core Clock (`nvrm-accel.cpp`, `xe/Info.plist` 0.1.4) |
| `patches/11-…` | SHA256SUMS | copied unchanged from extdisp-extend-20261215 (`5957809b`) |
| `build-accel-gs2.sh` | SHA256SUMS | gate (09+10+11 must rebuild `10eb6f93`: **passed**), then +12 twice: same sha, nm -u unchanged, warnings 41 -> 41 |
| `smc/SMCHPSensors.kext` | 1.0.1 now, see GS3 (1.0.0 `03d27a47…` was never shipped) | new VirtualSMC plugin, source `~/hackintosh/src/gpu-sensors/SMCHPSensors/` |
| `smc/OC-Kernel-Add-SMCHPSensors.plist` | | the Kernel -> Add entry |
| `build-smchps.sh` | SHA256SUMS | Lilu 05001c3 / MacKernelSDK 3f75008 / VirtualSMC SDK ebea726 (pins of build-smcbm.sh); builds twice, identical sha |

## GS3 (patch 13) + SMCHPSensors 1.0.1: GPU voltage test and per-core CPU voltage evidence (staged, NOT tested on hardware)

| file | sha256 |
|---|---|
| `accel-gs3/XeGfxAccel.kext` 0.1.5 = 0.1.4 + `patches/13-xegfxaccel-gs3-gt-voltage.patch` | `a56ec756d204e2a0340c5f7e695ad95b5768662d7215c7c5bcd90fa622890685` (base check: 09..12 rebuilt `2bd8eb47`; +13 twice identical; nm -u unchanged; warnings 41 -> 41) |
| `smc/SMCHPSensors.kext` 1.0.1 (replaces the unshipped 1.0.0) | `dfc0d401819ddcb7be9d39a99b8582c6d117db105c3f4f2f55645822f68e751f` (two identical builds) |

**Why it could not be tested now:** there is no read-only path from userland to GT MMIO on the running system (the old XeNative selector-18 reader is gone; neither the core nor the accel has a register-peek interface). Also, the machine is still running XeGfxAccel 0.1.2: the 0.1.3 and 0.1.4 installs take effect at the next boot. So the test is built into the kext and decides itself:
- **GPU voltage candidate:** GEN12_RPSTAT1 `0x1381b4` bits 10:0 × 2.5 mV. This is Linux i915 hwmon `in0_input`; upstream review says the field is only populated on discrete GPUs. It is in the same no-forcewake GT range as the 0x138108 RC6 counter GS1 already reads (MTL table: 0x40000-0x1901ef = none). The read is read-only and happens on each PerformanceStatistics/status read.
- **Gate (latched once it passes, for the boot):** at least 20 samples in 300..1500 mV, a spread of at least 25 mV, and the reading at the highest seen clock above the one at the lowest seen clock, with the two clocks at least 200 MHz apart. Until it passes, nothing is published (`debug.xegfxaccel_gpu_vgt_mv` = 0).
- After it passes, the value goes to PerformanceStatistics as `GPU Voltage(mV)` (not an iStat key) and to `debug.xegfxaccel_gpu_vgt_mv`. SMCHPSensors 1.0.1 reads that sysctl each second (kernel `sysctlbyname`, plain int, from its workloop thread) and serves it as SMC **VG0C** (flt V). VG0C reads 0 while the gate is closed or the accel is absent.
- **CPU voltage:** VCAC now also records the last MSR 0x198 voltage for every CPU the timer has run on. The status shows `per-cpu mV: N=… ` plus the `cpus seen` and `nonzero` masks. Sampling is opportunistic: there is no thread binding, so it takes a few minutes of mixed load to cover both P- and E-cores. A zero is treated as N/A, as HWiNFO does.

**Test after install (one boot each):** `sudo bash install-gpu-sensors.sh gs3`, reboot, then:
```
sysctl -n debug.xegfxaccel_gpu_sensors_status   # GS3 vgt raw / nonzero / plausible / min / max / at-act pairs / gate
# run a GPU load (WebGL aquarium / Metal demo) for a minute, then read it again
sysctl -n debug.smchps_status                  # needs SMCHPSensors 1.0.1 in OC: per-cpu mV under load (e.g. yes > /dev/null x N)
```
**How to read the result:**
- `nonzero 0` or a constant raw value means the GPU voltage source is **not usable on the iGPU (confirmed)**; VG0C stays 0. Then disable it: SMCHPSensors 1.0.1 still serves 0 there.
- `gate 1` means the voltage tracks the clock. VG0C is then live, and iStat shows it only if its MacBookPro16,2 recipe lists VG0C; check with `status` or a `-smchpprobe` boot.
- CPU: if every seen CPU is 0, there is no CPU voltage source (MSR 0x198 Vcc field unpopulated on Arrow Lake).

Rollback: `sudo bash install-gpu-sensors.sh gs3-back` (to 0.1.4) or `gs2-back` (to 0.1.3).

---

## GS2-1. GPU memory: what iStat reads (proven, disassembly of the daemon, `-[BBRStatisticsGPU processDeviceMemoryUsage:stats:]`)
- **Total** = the device's `memorySize`, set once when iStat finds the GPU from the GPU IOPCIDevice's `VRAM,totalMB` (else `VRAM,totalsize`, `VRAM,memsize`; the same keys in PerformanceStatistics are only used when that is 0). Here `VRAM,totalMB` = 16384, from **OpenCore DeviceProperties** `PciRoot(0x0)/Pci(0x2,0x0)`. So iStat's denominator is 16 GiB.
- **Used**, from PerformanceStatistics: model contains "intel" -> type 0 -> `gartUsedBytes`; if that is 0, `vramUsedBytes`. (Discrete type: `vramUsedBytes`, or total - `vramFreeBytes`.) Result = used / total, dropped if > 1.
- Before GS2 the family published `gartUsedBytes = 0` and no `vramUsedBytes` -> 0 % -> empty bar.
- `In use system memory`, `Alloc system memory`, `gpu-memory-info` are **not** read by iStat 7.50. `inUseVidMemoryBytes` is only used on pre-Mojave macOS.

## GS2-2. What patch 12 publishes
- `vramUsedBytes` = family `inUseVidMemoryBytes` + `inUseSysMemoryBytes` (the accelerator's own resource accounting); `vramFreeBytes` = `gartSizeBytes` (family budget, 10.67 GiB = RAM/3) - used. gart* keys untouched.
- **Limitation (proven by test):** a Metal process holding 320 MB of buffers/textures did not change any accel counter (`inUseVidMemoryBytes` stayed 36,864,000). XeMTLDriver allocates through the XeGfx core's DRM GEM (TTM), which the accelerator never sees, and the core exposes no usage counter (its only cross-kext DRM path, `xgDrmIoctl`, copies from user memory). So the bar will show ~37 MB of 16 GB (≈0.2 %), i.e. WindowServer/display resources only. The real fix is a **core** change: export the TTM TT-manager usage (what xe's `DRM_XE_DEVICE_QUERY_MEM_REGIONS` reports as sysmem `used`) through a platform function or property, which patch 12's `vramUsedBytes` can then carry. Not done here (core lineage is in flux with extdisp-extend; one change per build).
- recommendedMaxWorkingSetSize (Metal, measured) = 10,217,030,928 B (9.5 GiB). It is computed in userland (`nvmtl_vk_working_set`: 92 % of the Vulkan heap budget minus a reserve) and is not visible to a kext. If you want iStat's total to equal it, change OC DeviceProperties `VRAM,totalMB` to `<10 26 00 00>` (9744 MB). Optional; also changes "About This Mac".

## GS2-3. Core Clock(MHz) when idle
- CAGF (0xc60) reads 0 whenever the sample lands in RC6, and iStat drops 0, so the clock vanished at idle.
- Now: CAGF if > 0 (remembered); else, if the GT was awake during the interval (utilization > 0), the last awake CAGF (normally 1800 MHz, the SLPC min clamp); else RPn from MTL_RP_STATE_CAP 0x138000 bits 24:16 × 50/3 (expected 800 MHz, same forcewake-free range as 0x138108; sanity 100..3000). Read-only.
- `debug.xegfxaccel_gpu_sensors_status` gains `GS2 clock shown N (last awake N, rpn N) | mem vramUsedBytes N budget N`.

## GS2-4. SMC: what iStat shows, and what has a real source
**iStat's SMC sensor list is per-model and recipe-driven** (proven: of the ~150 SMC keys present, iStat recorded only TC1C..TC4C, PC0R, PCPC, PCPG, PCPT, PSTR, PPBR, VD0R, ID0R, F0Ac; e.g. TC5C..TC8C, TC0P, PC0C, PCPR, PCTR, PC3C/PCEC (DRAM), PDTR, B0AV, B0AC, TB0T exist with values and are ignored). The MacBookPro16,2 recipe is encrypted; I did not decrypt it. 14 more recorded hashes are not 4-char SMC keys (non-SMC sensors).

Already shown today (no change needed): CPU cores power PCPC + PC0R, GPU power PCPG, package total PCPT, system total PSTR, battery power PPBR, DC-in voltage VD0R and current ID0R, fan F0Ac.

| sensor | source | status |
|---|---|---|
| CPU core voltage | MSR 0x198 bits 47:32 /8192 | SMCProcessor already publishes it as **VC0C and it reads 0.000 V** (sampled on CPU 0, a P-core) -> the field looks unpopulated on Arrow Lake. SMCHPSensors samples it on every CPU its timer lands on and publishes the 2-s max as **VCAC** only if non-zero; status shows per-CPU evidence (`cpus seen / nonzero`). Expect 0 = **no CPU voltage source**. |
| GPU voltage | — | **unavailable**: no documented, safe GT voltage readout on Xe-LPG+ iGPUs (i915/xe hwmon `in0` is discrete-only); MSR 0x198 has no GT field. |
| Platform (PSys) power | MSR 0x64D × 0x606 unit | SMCHPSensors **PSYS** (flt W), only if the counter moves at start. New real source. |
| DRAM power | MSR 0x619 | already SMCProcessor PC3C/PCEC; not in iStat's recipe. |
| CPU/GPU/package power | 0x639/0x641/0x611 | SMCProcessor (shown). |
| battery V/A, DC-in V/A/W | EC via SMCBatteryManager d5 | already present (B0AV/B0AC/VD0R/ID0R/PDTR/PPBR/PSTR). |
| 3.3/5/12 V rails, memory voltage, PCH/SSD/backlight power | — | **unavailable**: no sensor on this board (EC exposes only battery/adapter; DSDT has no ACPI000D power meter/_PMM; NVMe reports power-state limits, not measured watts). |
| fan RPM | EC via SMCSuperIO | F0Ac (shown). |

**Whether iStat displays PSYS/VCAC depends on its recipe** (unknown key names). To find which voltage/power/current keys iStat's MacBookPro16,2 recipe asks for, boot once with **`-smchpprobe`**: SMCHPSensors then also registers 38 candidate keys (VC1C, VG0C, VM0R, VP0R, PG0R, PM0R, PZ0R, IC0R, …, value 0) and counts reads per key in `sysctl debug.smchps_status`. Any key iStat reads gets a count > 0 -> the next build maps PSys/voltage onto those names. (If every key gets reads, iStat reads all keys and the probe is inconclusive.) Remove the boot-arg afterwards (probe keys read 0 and may show as 0 W/0 V entries).

SMCHPSensors safety: read-only `rdmsr_carefully` on the timer's current CPU (1 s), no wrmsr, no mp_rendezvous, no MSR access in the sysctl handler (cached values only); keys do not collide with any existing key (checked against the live SMC list). Off: boot-arg `-smchpoff`.

## GS2 install (you; one change per boot)
1. **Accel (Aux KC):**
   ```
   cd ~/hackintosh/usb/gpu-sensors-20261215
   bash install-gpu-sensors.sh status        # expects XeGfxAccel 10eb6f93 (0.1.3) on disk
   sudo bash install-gpu-sensors.sh gs2      # 0.1.3 -> 0.1.4 in /L/E + Aux KC rebuild; refuses unless 10eb6f93 (or 0.1.4) is installed
   ```
   Reboot. Verify: `bash install-gpu-sensors.sh status` -> `vramUsedBytes` present, `Core Clock(MHz)` non-zero at idle, GS2 line in the status sysctl. iStat GPU memory bar ≈0.2 % (see limitation).
   Rollback: `sudo bash install-gpu-sensors.sh gs2-back` (0.1.3 from ../extdisp-extend-20261215/accel), or runtime `sudo sysctl debug.xegfxaccel_gpu_sensors=0`, or boot-arg `-xegfxaccelnosensors`.
2. **Next boot, SMCHPSensors (OCBOOT):** copy `smc/SMCHPSensors.kext` to `EFI/OC/Kexts/`, add the dict in `smc/OC-Kernel-Add-SMCHPSensors.plist` to Kernel -> Add after SMCSuperIO.kext, run ocvalidate, reboot. Verify `sysctl debug.smchps_status` (PSYS on/off + mW, VCAC evidence) and `~/hackintosh/tools/smc/smckeys PSYS; … VCAC`. Optional following boot: add `-smchpprobe`, use iStat for a few minutes, read `sysctl debug.smchps_status`, then remove it.
   Rollback: set Enabled=false (or boot-arg `-smchpoff`).
3. `bash install-gpu-sensors.sh status` also lists which SMC keys iStat has recorded (md5 match in its history DB).

---

# GS1 (history): GPU temperature, clock, utilization and power in iStat Menus

**Status: staged, not installed.** One kext: XeGfxAccel 0.1.2. It is the installed 0.1.1 (extdisp-extend X3, `609ca54f`) plus patch 10, so the extended-desktop work and GS1 coexist.

| file | sha256 | what |
|---|---|---|
| `accel/XeGfxAccel.kext` | `bb028fe3e5894787ebf908a7719f9e717e894747578524575156a78af0087cb2` (0.1.2, UUID 0FA2AEA4-9325-37C0-A213-8735FB82E7F9) | 0.1 `d035794a` + `patches/09` (X3) + `patches/10` (GS1) |
| `patches/09-xegfxaccel-x3-head5.patch` | SHA256SUMS | copied unchanged from extdisp-extend-20261215 |
| `patches/10-xegfxaccel-gpu-sensors.patch` | SHA256SUMS | this stage: `nvrm-accel.cpp` + `xe/Info.plist` (version 0.1.2) |
| `build-accel.sh` | SHA256SUMS | gates, then two builds |
| `install-gpu-sensors.sh` | SHA256SUMS | `status`, `accel`, `restore` |

## 1. What iStat Menus 7 reads (iStat Menus 7.50, read-only inspection)

### PerformanceStatistics: proven

This was proven by disassembling `Contents/Resources/com.bjango.istatmenus.daemon` (x86_64).

**What the daemon does with each IOAccelerator**
- It reads the IOAccelerator's `PerformanceStatistics` dictionary through `BBRStatisticsIOKitUtilities property:fromObject:`.
- It takes these keys:

| key | becomes |
|---|---|
| `Device Utilization % at cur p-state` | utilization; checked first |
| `GPU Core Utilization` | utilization; the value is divided by 1e7 (NVIDIA style) |
| `Device Utilization %` | utilization; the plain percentage, used if neither key above is there |
| `Core Clock(MHz)` | sensor `gpu-<id>-clock-core` |
| `Memory Clock(MHz)` | sensor `gpu-<id>-clock-memory` |
| `Fan Speed(%)` | sensor `gpu-<id>-fanspeed` |
| `Fan Speed(RPM)` | sensor `gpu-<id>-rpm` |
| `Total Power(W)` | sensor `gpu-<id>-power` |
| `Temperature(C)` | sensor `gpu-<id>-temperature` |

- A value of 0 is skipped.
- These sensors show in the Sensors module's Graphics group and in the GPU menu.

**What XeGfxAccel publishes today**
- `NMXAccel` publishes only the family's counters: `textureCount`, `surfaceCount`, `inUseVidMemoryBytes`, and so on.
- None of the keys above are there.
- iStat's history DB has one GPU entry (`gpumap`) but no rows in `gpu`, because it never gets utilization.

### SMC keys: partly proven

**How iStat names SMC sensors**
- iStat records each SMC sensor in its history DB under `md5(<4-char key>)`.
- Brute-forcing those hashes gives the keys it already reads from VirtualSMC on this machine: TC1C..TC4C, PC0R, PCPC, **PCPG**, PCPT, F0Ac, PSTR, PPBR, VD0R, ID0R.
- **PCPG** is SMCProcessor's package-graphics RAPL power, at 1.8 W average in the last 10 min. So iStat already shows a GPU power sensor from SMC. Its label comes from the model recipe.

**Why an SMC GPU-temperature key is speculative**
- `-[BBRStatisticsSensors intelGPUTemperature]` looks for a sensor that the recipe names `Intel GPU`.
- The per-model recipes (`BBRStatisticsKit.framework/Resources/MacBookPro16,2.recipe`) are encrypted, so which key (TCGC? TG0D? TG0P?) gets that name on MacBookPro16,2 is not known.
- So a VirtualSMC plugin for TG0D/TG0P/TCGC would be a guess. I did not build it.

### Other routes iStat has

- **powermetrics:** `/usr/bin/powermetrics --samplers cpu_power,gpu_power` gives `pm-gpu-freq`. It is Apple-GPU/IOReport based and gives nothing for this GPU.
- **IOReport:** iStat does not read IOReport channels here.

## 2. GPU sensor sources on Arrow Lake (what GS1 reads; nothing is written)

| value | register | proven? |
|---|---|---|
| clock | GT MMIO `0xc60` MTL_MIRROR_TARGET_WP1 bits 8:0 × 50/3 MHz | **Proven.** It is i915 `__read_cagf` for IP 12.70+, the same register the core's `debug.xegfx_gt` "act" comes from (act 1150 = raw 69 × 50/3). It needs no forcewake (MTL fw table: 0xc00-0xfff = 0) and reads 0 while the GT is in RC6. |
| utilization | GT MMIO `0x138108` GEN6_GT_GFX_RC6 residency, 1.28 µs units | The register and its units are from i915 `intel_rc6_residency_ns`, with no forcewake (0x40000-0x1901ef = 0). **The value is an approximation:** 100 − RC6 % (GT awake), not per-engine busyness. It is published only after the counter has moved once, so a GT with RC6 off never shows a fake 100 %. Not yet seen on hardware. |
| temperature | MCHBAR + `0x5980` PP1_TEMPERATURE (graphics plane, °C) | **Speculative.** The offset is from Intel client datasheets (PKG 0x5978 / PP0 0x597C / PP1 0x5980). Linux has no iGPU GT temperature (i915/xe hwmon temp is dGPU only). Self-check at start: MCHBAR 0x5938 must equal MSR 0x606's power unit, MCHBAR 0x5978 PKG_TEMPERATURE must match the MSR package temperature within 8 °C, and PP1 must be 15..115 °C. If any check fails, GS1 uses the fallback. |
| temperature (fallback) | MSR 0x1A2 TjMax − MSR 0x1B1 readout | **Proven** register (the same one SMCProcessor and HWPFix read; TjMax 105). This is the **package** temperature, not a GT sensor. |
| power | MSR 0x641 PP1_ENERGY_STATUS × MSR 0x606 energy unit | **Proven**: the same source as SMCProcessor's PCPG. It is rounded to whole watts, because an OSNumber cannot hold fractions. |

MCHBAR is found from host bridge 0:0.0 config 0x48/0x4C, and one page is mapped read-only and uncached. This is the same method HWPFix uses for MCHBAR + 0x59A0 (it works on this machine).

## 3. Implementation (patch 10)

**How the keys get into the dictionary**
- `IOAccelStatistics2::init` sets `PerformanceStatistics` once, as an OSSerializer that builds the dictionary on each read. This is in the 25G342 System KC disassembly.
- GS1 replaces that property, in `NVAccel::start` after the family start, with its own OSSerializer. On each read, that serializer:
  1. runs the family serializer into a scratch XML OSSerialize;
  2. turns it back into a dictionary with `OSUnserializeXML`;
  3. adds `Device Utilization %`, `Core Clock(MHz)`, `Temperature(C)` and `Total Power(W)`;
  4. serializes the result.
- No IOAccelStatistics2 vtable or layout is used.
- `stop()` puts the family serializer back.

**Locking and register access**
- No registry calls are made inside the callback. The sample state is under an IOLock.
- GT reads go through the existing watchdog-recorded `nvXeRd` on the BAR0 map that start() already keeps.

**New imports**
- The new imports all resolve in the Boot KC: OSSerializer::forTarget, OSSerialize::withCapacity, OSUnserializeXML, IOMemoryDescriptor::withPhysicalAddress, gIOServicePlane, sysctl_unregister_oid, IOPCIDevice::extendedConfigRead32.
- `kcabi linkcheck` passed with the installed kext as the baseline.
- The compiler warnings are 4 new IOPCIDevice deprecation warnings and nothing else.

**Off switches and diagnostics**

| switch | effect |
|---|---|
| default | on |
| `sysctl debug.xegfxaccel_gpu_sensors=0` (sudo, runtime) | passes the family dictionary through unchanged |
| boot-arg `-xegfxaccelnosensors` | the wrapper is never installed, the same as 0.1.1 |
| `sysctl debug.xegfxaccel_gpu_sensors_status` (no root) | read-only: clock, RC6 raw, util, temperature source, MCHBAR boot check values, PKG/PP0/PP1 now, PP1 mW |

**Why it is on by default**
- Every source is a read of an always-on register or an architectural MSR.
- Installing the kext is itself the opt-in.

## Reproducibility (all here, no sudo)

**Gates:**
- The unmodified `NvGfx-idrfix` copy rebuilds `d035794a` (0.1).
- `+09` rebuilds **`609ca54f`, the installed accel**.

**Patched build:**
- `+09 +10` was built twice and gave `bb028fe3…` both times.
- Command: `bash build-accel.sh` (SDK MacOSX15.4, `~/src/deps/open-gpu-610.57.04` headers, ad-hoc codesign).
- Work tree: `~/hackintosh/src/gpu-sensors/accel-build`. Patch sources: `~/hackintosh/src/gpu-sensors/{a,b}`.

## Install (user, sudo; one change per boot; no OCBOOT change)

```
cd ~/hackintosh/usb/gpu-sensors-20261215
bash install-gpu-sensors.sh status          # expects XeGfxAccel 609ca54f on disk
sudo bash install-gpu-sensors.sh accel      # /L/E swap + Aux KC rebuild (refuses unless 609ca54f is installed)
# reboot
```

**After the install**
- extdisp-extend's own `install-extdisp-extend.sh accel` will refuse, because the installed sha is no longer one it knows. That is intended.
- Its `restore` would put back 0.1 and drop both X3 head 5 and GS1.
- A future X3 accel change must be rebased on patch 10.

## Verification after the reboot

1. `bash install-gpu-sensors.sh status` should show:
   - `GS1 enable 1 wrapped 1`;
   - a clock that matches `debug.xegfx_gt` act;
   - `temp … from mchbar-pp1` or `msr-package`;
   - `mchbar state 1` (PP1 accepted) or -1/-2/-3/-4 (fallback; the boot values are in the line).
2. Run `ioreg -rw0 -c IOAccelerator -d1 | grep PerformanceStatistics`. It should contain the four keys. Utilization appears from the second read on (≥ 250 ms apart).
3. **PP1 plausibility:** run a GPU load (a WebGL/Metal demo). PP1 should rise while PKG and PP0 stay closer to the CPU load. If PP1 just tracks PKG, it is still a valid plane temperature, but say so in the notes.
4. **iStat Menus:** the GPU menu should show a utilization graph and history. Sensors should list GPU temperature, clock and power under Graphics. Activity Monitor GPU History should show a graph too.

## Rollback

- **Runtime:** `sudo sysctl debug.xegfxaccel_gpu_sensors=0` (pass-through).
- **Next boot only:** boot-arg `-xegfxaccelnosensors`.
- **Full:** `sudo bash install-gpu-sensors.sh restore` puts XeGfxAccel 0.1.1 `609ca54f` back from `../extdisp-extend-20261215/accel` and rebuilds the Aux KC, then reboot.

## Not done, and why

- **VirtualSMC "SMCXeGfx" (TG0D/TG0P/TCGC):**
  - Not built: which SMC key iStat labels as the GPU on MacBookPro16,2 is inside an encrypted recipe.
  - GPU power already reaches iStat through PCPG.
  - If wanted later, it can read the same MCHBAR PP1 value. It would go in OCBOOT Kexts.
- **Engine-busy utilization (i915 PMU-style):** it would need a core change (Aux KC + core rebuild). The RC6-based value is accel-only.
