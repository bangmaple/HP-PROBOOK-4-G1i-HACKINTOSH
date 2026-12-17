# sleep-drain-20261218: why battery sleep still drains, and what to try next

Nothing here is installed. Nothing in OCBOOT or /Library was changed. The kit has one read-only script.

## Where we are (local evidence, 12-18)

* Best measured sleep: 12-17 05:49-09:29, 3 h 40 min on battery, lid closed, 100 -> 76 %.
  4462 mAh x 24 % = ~1070 mAh, ~290 mA, **~3.7 W** at 12.5-13 V. The "6 W" figure is from 12-16, before the
  Realtek L1.2 fix (`-rtlsleepl12` + `-s0ixl12`). A real MacBook or Linux on ARL with S0ix sits well under 1 W.
* That sleep: package PC2 11.5 %, PC6 0, PC10 0, LLC flushed 97 %, cores CC6/CC7 95-99 %, S0i2.x 0 ms on both PMCs.
  The PMC's "latched at last C10 entry" block never changed under macOS, so the compute die never asked for package C10.
* Dark wakes in that window: 7 ECWK wakes of 45 s plus RTC maintenance wakes of 0 s. That is about 2 % awake,
  roughly 0.1-0.2 W. It is not the main cost.
* No battery sleep since then except the 14:37 one that hit the "Non-monotonic time" panic, so there is no newer
  measurement.

## Ranked blockers

### 1. Both GPU tiles leave RC6 for the whole sleep (code path proven; effect on PC10 not yet measured)

* Awake, RC6 works. XeGfxAccel reads the render-GT RC6 counter (MMIO 0x138108). At the desktop it shows 3-4 %
  utilisation, which means about 96 % RC6. So GuC-controlled RC6 is fine while awake.
* At every Deep Idle sleep, XeGfx runs `intel_gt_suspend_late` for GT0 and GT1. The Linux code returns early for
  s2idle at this point. Under XNU that `#ifdef __linux__` return is compiled out, so the driver goes on to:
  * `intel_rps_disable`, `intel_rc6_disable` and `intel_llc_disable`;
  * `gt_sanitize`, whose `intel_uc_reset` resets the GuC.

  See `drm-kmod/drivers/gpu/drm/i915/gt/intel_gt_pm.c:360-395` and `:181-228`.
* The earlier R1 log showed `rc6 ... enabled 0`, so the explicit `intel_rc6_disable` returns early. With GuC RC,
  though, the GuC is what drives RC6 entry, and `gt_sanitize` resets it anyway. After that nothing puts the GT into
  RC6. PCI D3hot (`xegfxpcipm=3`) does not power-gate an integrated GT.
* A GT outside RC6 stops the package at PC2. That fits PC2 with no PC6 or PC10 and all cores deep.
* **Fix: already built, never tested.** The installed core13 48f31909 contains patch 55. The boot-arg
  `xegfxs2idlerc6=1` makes `suspend_late` take the Linux s2idle early return. That skips the RPS, RC6 and LLC
  disables and `gt_sanitize`.
  * `install-rc6.sh rc6 on` refuses to add it because it expects core9. Add the token to the OCXE boot-args yourself.
  * Boot-args are now 897 bytes; they will be 914 afterwards, still under the 1023 limit.
* Resume needs no change: it is the path Linux takes after every s2idle (sanitize, then re-enable).

### 2. C1 auto-demotion stays on during sleep (Linux clears it; cheap; probably second order)

* `Last 0xE2 at sleep` = 0x74008008, and bit 26 (C1 auto-demotion) is set.
* Since Oct 2024, Linux `intel_pmc_core` `cnl_suspend()` clears `NHM_C1_AUTO_DEMOTE` on every online CPU for
  s2idle. The MTL, ARL and LNL `.suspend` hooks all use it. The reason given upstream: "aggressive C1 auto-demotion
  may lead to failure to enter the deepest C-state during suspend-to-idle, causing high power consumption".
* Neither S0ixStandby nor HWPFix writes 0xE2 here. S0ixStandby only reads it.
* Why it is probably second order: the cores already reach CC6/CC7 95-99 %.
* **Fix (not built):** HWPFix already has a per-core hook that XCPM calls on every core, with no rendezvous. In that
  hook, clear bit 26 using `wrmsr_carefully`. CFG lock only covers bits 15:0, so bit 26 can be written.
  Gate it behind an opt-in boot-arg (for example `hphwp_c1demote=0`).
* Try it only if blocker 1 does not move PC6/PC10.

### 3. Already handled, so nothing to add (checked)

* NPU 00:0b.0 (8086:7d1d), GNA 00:08.0 (774c), DTT 00:04.0, PMT 00:0a.0, CSE 00:16.0 and the 00:1e.x devices are
  put into D3hot at sleep by S0ixStandby `-s0ixd3` (`D3 devices`).
  This matches Linux `arl_h_d3_fixup()`, which handles only 0x7d1d and 0x774c. No IPU (00:05.0) is present.
  **No SSDT is needed**, so none is staged.
* NVMe 01:00.0: L1.2 on. Realtek 02:00.0: L1.2 armed for sleep. CNVi, CSE_D3, USB2 PLL and TCSS_PG are not in the
  required mask. TCSS is in D3cold.
* The IOE TMU/BCLK/fabric PLL "NO" bits are a C0 snapshot taken before the halt (see sleep-deep-review). They can
  only be judged once package C10 is reached.
* Linux also LTR-ignores the Intel GbE during suspend. This machine has no Intel GbE (the LAN is Realtek on RP05),
  and the IOE LTR-ignore test (step G) changed nothing.

### 4. Later, only after PC10 > 0

* The ACPI PM timer: coreboot sets `ACPI_TIM_DIS` (0xfe4018fc bit 1) for XTAL shutdown. It matters only for S0i2.2.

### Not sleep, but battery: the GT floor is pinned to RP0

* `debug.xegfx_gt`: min 2250 max 2250 (CoreMonitor owns the CPU/GPU knobs). This costs awake power, not sleep power.
* RC6 still works awake. It is the user's choice; this kit leaves it alone.

## Measurement plan (one change per boot)

`rc6-sleep-probe.sh` (sha256 `23f78ee1536731aaa630c7e1a32f1a263c2d2d36378f1697bfd5a66c3fa3d3bb`) is read-only. It
reads the battery charge, the render-GT RC6 counter from `debug.xegfxaccel_gpu_sensors_status`, and S0ixStandby's
last-halt residency. The counter is 32 bit at 1.28 us, so it wraps after 5497 s: **keep each sleep between 30 and
85 min.**

**Step A (now, no reboot):**

1. Unplug.
2. Run `zsh ~/hackintosh/usb/sleep-drain-20261218/rc6-sleep-probe.sh before`.
3. Close the lid for 45-60 min.
4. Open it and, within 10 min, run `zsh ~/hackintosh/usb/sleep-drain-20261218/rc6-sleep-probe.sh after`.
5. Also run `zsh ~/hackintosh/usb/sleep-pc10-20261217/sleep-test.sh after A`.

Expected if blocker 1 is real: render-GT RC6 near 0 % of the sleep and PC6/PC10 0. If RC6 is near 100 % already,
blocker 1 is ruled out: skip B and go to blocker 2.

**Step B (one boot):**

1. Back up the OCXE config.
2. Add `xegfxs2idlerc6=1` to the OCXE boot-args. Make no other change, then run ocvalidate.
3. Reboot and stay up more than 2 min.
4. Repeat step A.

Expected: render-GT RC6 near 100 % of the sleep, PC6 and/or PC10 above 0, the latched-blocker block in the
S0ixStandby report changes, and drain falls below about 3.7 W.

After wake, check:

* the screen;
* a video and a Metal app;
* `debug.xegfx_gt` (slpc 1);
* no `wedged` in XeGfxPM.

**Rollback:** remove the token. If a wake hangs on the GPU, boot the OC profile, then remove it from OCXE.

**Step C:** only if B leaves PC10 at 0. Build the HWPFix C1-demotion opt-in (blocker 2) and test it the same way.

## Proven vs speculative

* Proven:
  * the XeGfx sleep path disables RPS, RC6 and LLC and resets the GuC (source and installed binary, deep review);
  * RC6 works awake (RC6 counter);
  * E2 bit 26 is set at sleep;
  * Linux clears bit 26 for ARL s2idle;
  * NPU and GNA are put into D3 at sleep;
  * the 3.7 W figure.
* Speculative:
  * that GT RC6 is the package-C10 holder (step A shows it, step B proves it);
  * that C1 auto-demotion matters here.
