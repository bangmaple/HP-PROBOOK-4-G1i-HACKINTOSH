# xegfx-s0ix-20261216: iGPU 00:02.0 stays in D0 at S0ix sleep

Nothing is installed. Build only. This changes the XeGfx core only: `xg_pm.cpp` (XeGfxResident power driver) and `xg_i915_pm.c` (the i915 suspend wrapper). XeGfxAccel and XeGfxDisplay are not touched.

## Evidence chain

| # | Fact | Source | Status |
|---|---|---|---|
| 1 | At the Deep Idle sleep action, `PCIe link PM at sleep` shows `00:02.0 8086:7d51 (integrated) D0`. Functions with drivers that enable PCI PM read D3 at the same moment (xHCI 00:14.0, Wi-Fi 00:14.3, I2C 00:15.x, HDA 00:1f.3). | S0ixStandby ioreg, sleeps #3-#10 | proven |
| 2 | XeGfxPM reports `suspend rc 0 step 3` (about 310 ms). The log says `XEGFX: pm: suspended in 312305 us (D3hot, s2idle)`. "D3hot" in that line is hard-coded text, not a read-back. | `xg_i915_pm.c`, kernel log 21:45:33 | proven |
| 3 | The LinuxKPI `pci_set_power_state` is **not** a no-op. The chain is: `i915_drm_suspend_late` -> `pci_set_power_state(D3hot)` -> LinuxKPI inline `pci_set_powerstate` -> vgapci -> shim `xg_pci_set_powerstate_method` -> PMCSR write through `IOPCIDevice::extendedConfigWrite16`, then a 10 ms delay. So the write is issued. Nothing checked whether it reached PMCSR or stayed there. | `xkpi/.../linux/pci.h:531`, `shim/src/fbsd/xg_pci.c:2006`, `shim/src/xnu/xg_pci.cpp:66` | proven (source) |
| 4 | On macOS the PCI D-state for system sleep belongs to IOPCIFamily. IOPCIFamily writes D3hot when the nub powers down and D0 + its config restore at wake, but only if the driver called `enablePCIPowerManagement(D3)` (SDK `IOPCIDevice.h`: "If state is kPCIPMCSPowerStateD0 then PCI Power Management is disabled"). XeGfx never calls it. On this machine, Wi-Fi with `-s0ixwifipm` (the same call) goes from D0 awake to D3 at sleep. | grep of the core tree; S0ixStandby `setupWifiPM` + its at-sleep dump | proven |
| 5 | The 00:02.0 IOPCIDevice has `CurrentPowerState 2` and `MaxPowerState 3`. XeGfxResident is its power child. During system sleep it goes to state 0 (input requirement 0), so it does not hold the nub at 2. | ioreg | proven (awake), sleep-side inferred |
| 6 | GFX0 `_PS0` / `_PS3` are empty (ssdt `IgfxSsdt`). ACPI does nothing for the D-state, either way. | acpi-dump/dsl/ssdt17.dsl:1820 | proven |
| 7 | **No DMC firmware.** Every boot logs `Failed to load DMC firmware i915/mtl_dmc.bin (-2). Disabling runtime power management.` core-x6b embeds only GuC/HuC/GSC. Without DMC there is no DC5/DC6 while awake. For system s2idle, display ver >= 11 always allows DC9, so `intel_power_domains_suspend` still runs `icl_display_core_uninit` and `bxt_enable_dc9` (drm-kmod `intel_display_power.c:2095/2256`). | kernel log 22:09:29, `link.sh` resources | proven: no DMC. Unknown: whether DC9 actually latched |
| 8 | At suspend_late: `i915 raw-wakerefs=1 wakelocks=1 on cleanup`. One runtime-PM wakeref is still held. It is not the DMC one: `intel_dmc_suspend` drops that. Its owner is unknown. Display core uninit does not depend on it. | kernel log 21:45:33.713 | proven warning, effect unknown |

**Root cause (best supported):** item 1 plus items 3-4. XeGfx relies on its own PMCSR write from inside the child's `setPowerState(0)`. The IOPCIDevice, which owns the function's sleep D-state on macOS, never had PCI PM enabled. What still needs proof is which of two things happens:

* (a) the shim's write does not land;
* (b) IOPCIFamily's own power-down or save of the nub leaves PMCSR at D0 again.

Patch 44 tells (a) from (b) on the first sleep, and the flag fixes both cases.

## Patch 44 (`patches/44-xegfx-core-s0ix-pci-d3.patch`)

1. **Read-back, always on, read-only.** Right after `suspend_late`, `xg_i915_pm.c` reads PMCSR. It walks the config capability list by hand, because `pci_find_capability` needs a newbus method the shim lacks. If the device still reads D0, it also reads `DC_STATE_EN` (0x45504; bit 3 = DC9) and `PWR_WELL_CTL2` (0x45404) with raw reads, and records `intel_dmc_has_payload`. The values appear in `XeGfxPM` as `late pmcsr 0x.... dc 0x........ pw2 0x........ dmc N`. With the flag off, behaviour is otherwise unchanged.
2. **Boot-arg `xegfxpcipm=1`, default off.** On `kIOMessageSystemWillSleep`, `enablePCIPowerManagement(kPCIPMCSPowerStateD3)` is called on the GPU nub. IOPCIFamily then writes D3hot itself when the nub powers down. At wake it writes D0 and restores config before XeGfxResident's resume. At `kIOMessageSystemHasPoweredOn` the call is made with `D0`, which turns PCI PM off again. Restart, shutdown and idle therefore behave exactly as before. If i915's suspend fails, PCI PM is turned off at once, so a running GPU is never put in D3hot. The pattern is the one `-s0ixwifipm` already uses for Wi-Fi.

Not included, on purpose: DMC firmware. It is a separate and larger change: the earlier core-dmc staged `mtl_dmc.bin` and was never tested. It matters for DC6 and PC10 while awake. For sleep, DC9 does not need it (item 7). Make it the next step if the read-back shows `dc` without bit 3.

## Build (reproducible)

`bash build-core-s0ix.sh` does the following:

1. Copies `src/extdisp-extend/x6b-core/NvGfx-shutdown-x3-rev2` to `src/xegfx-s0ix/tree`. That is the tree that built the installed core.
2. Rebuilds it unmodified. This gate gives **b46429e3**, which equals `/Library/Extensions/XeGfx.kext`.
3. Applies patch 44 and builds twice: **37fa76846f1a136e24b51278116dd7ed4acd71f45d28333a7abdae413747e862** both times. UUID 73E3B2BE.
4. Checks: the `nm -u` imports are identical to b46429e3, the marker strings are present, and the GuC/HuC/GSC blobs are there. `CFBundleVersion` is still 0.0.44: identify the build by sha256. Hashes are in `SHA256SUMS`.

## Install: one change per boot, OCXE

**Boot 1 (diagnostic only):**

1. `sudo bash install-xegfx-s0ix.sh core`. This saves b46429e3 to `/var/db/hp-xegfx-s0ix/` and rebuilds the Aux KC only.
2. Reboot to OCXE.
3. Run `bash install-xegfx-s0ix.sh status`. The core must be 37fa7684, and `XeGfxPM` must end in `late pmcsr ...`.
4. Run the sleep test below.

**Boot 2 (the fix):**

1. `bash install-xegfx-s0ix.sh pcipm on`. This adds `xegfxpcipm=1` to the OCXE boot-args (698 -> 711 bytes) and runs ocvalidate. Tested on a scratch copy of the config: on/off gives a byte-identical file and "No issues found".
2. Reboot to OCXE. `XeGfxPM` must say `xegfxpcipm=1 (IOPCIFamily D3hot at sleep)` about 60 s after boot.
3. Run the sleep test again.

## Sleep test

Use the procedure in `usb/s0ix-blockers-20261216/README.md`: on battery, Ethernet out, 20+ min lid sleep. Within 10 min of the wake, run `sleep-cores.sh after` and `s0ix-report.sh`. Then check:

* `ioreg -l -w0 | grep '"XeGfxPM"'`:
  * Boot 1: `late pmcsr 0x..03` means the shim's D3hot landed, and IOPCIFamily (or something after it) put the GPU back in D0: case (b). `late pmcsr 0x..00` means the write did not land: case (a). In case (a), `dc` bit 3 (0x8) set means DC9 was reached, and `pw2` 0 means every power well was released.
  * Boot 2: `resume rc 0`, `wedged 0x0`. The screen must come back.
* `ioreg -r -c S0ixStandby -w0 -d1 | grep -oE '"00:02\.0 [^"]*"'`: `PCIe link PM at sleep` must read **`00:02.0 ... D3`**. The `D3 devices` list never shows 00:02.0: it lists only the driverless functions S0ixStandby parks itself.
* `ARL last sleep`: whether `IOE_COND_MET_S02I2_x` turns 1, `CPU_C10`, and PC10 / S0i2 residency. These are only fully readable with s0ix-blockers patch 06 and `-s0ixssramen`.

## Rollback

* Flag only: `bash install-xegfx-s0ix.sh pcipm off`, then reboot. This alone is the kill switch: patch 44 with the flag off differs from b46429e3 only by the read-back.
* Core: `sudo bash install-xegfx-s0ix.sh core-back` restores b46429e3 from `/var/db/hp-xegfx-s0ix/` or from `usb/extdisp-extend-20261215/core-x6b`, then rebuilds the Aux KC. Reboot.
* Booting the OC profile does not undo the core: /L/E is shared. It does drop the flag.

## Risks / not verified

* Not run on hardware: no sleep or reboot was done by the agent.
* With the flag, this is the first time 00:02.0 really sits in D3hot. Recovery depends on IOPCIFamily's D0 + config restore happening before i915 `resume_early`. That is the IOPM order (parent on before child), but it is untested here. Possible symptom: black screen or `wedged` after wake. Recovery: hard power-off, then `pcipm off`.
* If the nub never goes below power state 2 during sleep (another power child holds it), the flag has no effect. Boot 1 and Boot 2 then read the same.

## Panic 22:09 (spindump stackshot, "NMI pending on cpus: 0 14", 15 of 16 acks)

Delivering an NMI does not depend on the interrupt flag. XeGfx's interrupts-off regions cannot stop a CPU from taking an NMI. These regions are LinuxKPI `spinlock_enter`, the `xg_sched` raw spin locks, and the thread-shadow insert (`shim/src/fbsd/xg_kern.c:91,241`, `xg_sched.c:95`). The suspend and resume path runs in thread context on the IOPM work loop and was idle for 14 minutes before the panic.

A CPU misses an NMI when it is:

* in SMM,
* already inside an NMI, or
* parked in a state that an NMI does not wake (offline, or waiting for INIT/SIPI).

The prime suspect is therefore S0ixStandby patch 05 `-s0ixidleoff` ("Deep Idle other CPUs halt->off"), not XeGfx. Not proven.

## Update 12-17: hardware result with 37fa7684 + xegfxpcipm=1, and patch 45

The boot from 22:26 ran 16 lid sleeps over about 1.5 h on battery. Every wake was clean: `resume rc 0`, `wedged 0x0`, screen fine.

**00:02.0 is in D3 now: the fix in patch 44 works.**
* S0ixStandby `PCIe link PM at sleep` reads `00:02.0 8086:7d51 (integrated) D3`. Awake it reads D0.
* `late pmcsr 0x0008` does not contradict this. It is sampled in `xg_i915_pm.c` right after i915's suspend_late. That is earlier than the moment the IOPCIDevice powers down, which is when IOPCIFamily writes D3hot (the child's setPowerState(0) runs first, then the parent's).
* The S0ixStandby value is the later reading, taken at the sleep action, so it is the one that counts.
* 0x0008 decodes as: PowerState D0, NoSoftReset = 1. So D3hot -> D0 keeps the config, which is why the wakes are clean.

**Why i915's own D3hot write never landed (proven from source).** The two sides disagree on the value of "D3":
* LinuxKPI `PCI_D3hot` = `PCI_POWERSTATE_D3_HOT` = **3**.
* The shim's `xg_pci_set_powerstate_method` (`shim/src/fbsd/xg_pci.c:2036`) only has `case PCI_POWERSTATE_D3:`. In FreeBSD that is `PCI_POWERSTATE_D3_COLD` = **4**.
* So a request for state 3 falls to `default: return EINVAL`. LinuxKPI's `pci_set_power_state` ignores the return value. Nothing is written and nothing is logged.
* `xg_pci_get_powerstate_method` has the same mismatch: it returns 4 for a device in D3hot.
* Not changed here: IOPCIFamily now does the D3hot itself, and fixing the shim would change default behaviour on every sleep. If it is ever fixed, D3_HOT must map to PMCSR D3 in both methods.

**DC9 decode.**
* `dc 0x00300008` = `DC_STATE_EN`:
  * bit 3 `DC_STATE_EN_DC9` = 1: DC9 is programmed.
  * bit 20 `HOLD_PHY_PG1_LATCH` and bit 21 `HOLD_PHY_CLKREQ_PG1_LATCH` = 1.
  * bits 1:0 (DC5/DC6) = 0, as required.
* `pw2 0x0000000d` = `PWR_WELL_CTL2`. On ICL and later, request = bit 2*idx+1 and state = bit 2*idx, with idx 0 = PW_1 and idx 1 = PW_2:
  * bit 0: PW_1 state on;
  * bit 2: PW_2 state on;
  * bit 3: **PW_2 still requested by the driver.**
* `dmc 0`: no DMC firmware.
* So DC9 was programmed while PW_2 was still on.
* i915's own guard does not catch this. `assert_can_enable_dc9` checks PW_2 with the SKL index 15 (bit 31), so on MTL/ARL it can never warn.

**Who holds PW_2 (proven).**
* The HDMI audio A1 code (`xg_display_hook.c` `xg_audio_power_up`, NVRAM `xegfx-disp-audio` = 2 here) takes `intel_display_power_get(POWER_DOMAIN_AUDIO_PLAYBACK)` once and holds it "for the boot".
* On MTL/ARL, `POWER_DOMAIN_AUDIO_PLAYBACK` is in `XELPDP_PW_2_POWER_DOMAINS` (drm-kmod `intel_display_power_map.c:1444`).
* That held reference is also the `i915 raw-wakerefs=1 wakelocks=1 on cleanup` warning seen at every suspend_late.
* Linux drops the same reference through the audio component's `put_power` when HDA suspends.

**Patch 45 (`patches/45-xegfx-core-s0ix-audio-pw2.patch`, on 37fa7684 -> core-s0ix45 e5148648):**
* Enabled by `xegfxpcipm=3`: bit 0 = PCI PM as before, bit 1 = this patch. With `=1` the core behaves like 37fa7684.
* `xg_i915_pm_suspend` calls the new `xg_display_audio_suspend()` before i915's prepare. It puts the AUDIO_PLAYBACK wakeref.
* `xg_display_audio_resume()` (already called after resume's complete) takes it again before it rewrites the codec registers.
* A failed suspend takes the reference back at once.
* `XeGfxPM` gains `aud 1` (released during the last sleep).
* Build: gate b46429e3, then 44 (37fa7684 reproduced), then 45 built twice: **e5148648d3d401750b54deba0580d15528b2f5e6e7b6bd1e03043298fb57d3e6** (UUID AC16504F). `nm -u` imports are identical to b46429e3.

**Install, one per boot:**
1. `sudo bash install-xegfx-s0ix.sh core45`, then reboot. Behaviour is the same as now, because the flag is still 1.
2. `bash install-xegfx-s0ix.sh pcipm 3`, then reboot. This replaces `xegfxpcipm=1`.
3. Sleep test. Expect:
   * `XeGfxPM ... pw2` with bit 3 clear (0x1 or 0x5 at most) and `aud 1`;
   * no `raw-wakerefs=1 on cleanup` line;
   * `00:02.0 ... D3` at sleep;
   * HDMI audio still listed in Sound after the wake.

**Rollback:** `pcipm on` (back to =1) or `pcipm off`. Core: `core-back`, which restores b46429e3. 37fa7684 stays staged in `core-s0ix/`.

**Not fixed here (outside the GPU): the IOE blockers.** These are now readable with `-s0ixssramen`:
* `TCSS_PG NO`, `USB3_PLL_OFF NO`, `IOE USB_DEVICE_ATTACHED NO`, `TMU_PLL_OFF NO`;
* "IOE IPs powered at halt: TCSS FIACPCB_P FIACPCB_P5 FIA_P5 FIA_P".

So the Type-C subsystem (CPU xHCI 00:0d.0, TBT DMA, FIA) is not power-gated. `DISP_VNN ok`: the display is no longer the IOE holder. Patch 45 may still matter for PW_2 and the package. The next owner is the TCSS/USB side, and that is not XeGfx.
