# boot-logo-20261217: no black flicker when XeGfx takes the panel at boot

Nothing is installed. This folder holds builds only.

The logo scale is out of scope. The coordinator set OpenCore `UEFI/Output/UIScale` to 1 in OC and OCXE, so boot.efi now draws 1x. IOGraphics also hands the kernel console scale 1 at 1920x1200 (see "Scale" below). This change does not touch the scale.

## What the user sees

The progress bar reaches about 50 %. The screen then goes black for about 1 s, and the logo comes back.

## Evidence (boot 2026-12-17 00:31:45, core e5148648, display 148625e7)

| # | Fact | Source | Status |
|---|---|---|---|
| 1 | At stage 4, the K2 boot commit is a **full modeset**. Log: `kms: commit 1920x1200@60/8bpc -> 0 in 1114951 us`, then `committed ... ok: modeset initial_fastset -1`. A full modeset turns the pipe, the port and the eDP panel power off and back on. | kernel log 00:31:47.98 to 49.13 | proven |
| 2 | The firmware pipe already ran exactly that mode: `crtc pipe A active 1 1920x1200 clock 154260 bpp 24 port_clock 270000 lanes 2`. The commit picked the same values. The modeset is forced by the code, not needed by the hardware. `xg_kms_check_one()` always sets `mode_changed = true` when it is given a mode. | log; `xg_display_hook.c` (xg_kms_check_one, xg_display_kms_check) | proven |
| 3 | The commit puts a placeholder framebuffer on the plane. Its pages are zero, so the panel shows black. The code says so: "its pages are zero, so the panel shows black until the first flip". | `xg_display_hook.c` K2 comment | proven |
| 4 | XeGfxDisplay's first present comes at 00:32:00.646 (`M3d: first present accepted ... head 4 now scans our buffer`). Its scanout is also zeroed when it is allocated (`memset(kva, 0, size)` in the core's scanout alloc). IOFramebuffer::initFB draws the logo only after open(). | log; `xg_display_hook.c` scanout alloc; IOGraphics `IOFramebuffer.cpp` initFB | proven (source). The length of the black gap before initFB draws is not measured. |
| 5 | The log puts about 11 s between the commit (49.13) and the first present. The user reports about 1 s of black. Early-boot log timestamps may be compressed, so the exact visible length is unclear. Both gaps are covered below. | log | open question |

**Root cause:** at takeover, the core power-cycles the panel with a full modeset it does not need (fact 2). It then scans out a zero placeholder (fact 3), and after that a zero scanout until IOGraphics draws (fact 4). Linux i915 avoids this with `intel_initial_commit()`: it commits the read-out firmware state, which is a fastset with no power cycle when `initial_fastset_check` passes. WhateverGreen does the image part on real Intel framebuffers: `gfxrst` FB_COPY is the default for Intel, and it copies the console image into the new framebuffer around `IOFramebuffer::initFB`. Sources: WhateverGreen README (`gfxrst=1` "Prefer drawing Apple logo at 2nd boot stage instead of framebuffer copying"; `gfxrst=4`), and `kern_weg.cpp` `wrapFramebufferInit` (FB_DETECT becomes FB_COPY on Intel). Local copies are in `~/hackintosh/downloads/weg-readme-20261217/`.

## Fix: boot-arg `xegfxfastboot` (bits). 0 or absent = the old behaviour exactly.

* **bit 0 (core, patch 46): copy the image.** Before the K2 commit, the core copies the boot console into the placeholder. That console is boot.efi's GOP framebuffer, with the logo and the kernel's progress bar. The core gets the console with `IOPlatformExpert::getConsoleInfo()`, so it gets the physical address the console itself draws to. It maps that with WC, the console's own type, then does a WB pin_map of the placeholder and a clflush. The copy is skipped and logged when:
  * the geometry is not 1920x1200x32 on both sides;
  * the console is no longer the firmware's.

  Log: `kms: fastboot copy: ... in N us`.
* **bit 1 (core, patch 46): fastset instead of a modeset.** This applies only when the firmware pipe drives the eDP in the panel's preferred mode, matched on h/v active, totals and clock within 1 %, with no joiner. The core then commits the read-out state with the placeholder on the plane, as `intel_initial_commit()` does (`xg_kms_check_one(..., mode=NULL, commit)`). The log shows the verdict: `committed fastboot readout ok: fastset|unchanged|modeset`. If the commit is refused, the old 60 Hz full modeset follows (`kms: fastboot commit refused`). A K4 boot, where the saved desktop differs, is unchanged.
* **bit 2 (XeGfxDisplay 0.7.3, patch 47): fill the scanout.** Once, before the first M3d present, the same console image goes into the scanout, so the first frame is not black. The console is still the firmware's at that point, because IOGraphics moves it only after open(). Log: `fastboot: boot console 1920x1200 copied into the scanout in N us`.

So `xegfxfastboot=7` keeps the logo on the panel through the whole takeover. Between the copy and IOGraphics' redraw, the progress bar holds still.

### Scale (no change needed, for the record)

`IOFramebuffer::findConsole()` passes `v_scale = __private->uiScale` to the kernel console. `setupForCurrentConfig()` sets uiScale to 2 only when the active size is at least 2048x1280 and above 150 dpi (`IOFramebuffer.cpp` about line 10714). At 1920x1200 the result is 1. In `initFB`, the logo scale follows the boot console's `v_scale` (line 9753), which is now 1. boot.efi, initFB and the kernel progress UI therefore all agree on 1x. Under UIScale 2, the same rule made the logo come back small.

## Builds (reproducible, gates first)

| Item | sha256 | Base / gate |
|---|---|---|
| `core-fastboot/XeGfx.kext` | `efc001e2d4190bd0021357fe2ea02ad3fa06756d681b5b69843ce5df06682c7a` | x6b-core tree + 44 + 45 rebuilds **e5148648** (installed), then + 46. Built twice, identical. |
| `display-fastboot/XeGfxDisplay.kext` 0.7.3 | `b58682cf73ccd9ee613e35e4c49562ff5d65420c5cc403c21b67932a428ba22c` | display-info + 08/28/30/38/39 rebuilds **148625e7** (installed), then + 47. Built twice, identical, no warnings. |

* Commands: `bash build-core-fastboot.sh` (or `--gate`) and `bash build-display-fastboot.sh` (or `--gate`).
* Trees: `~/hackintosh/src/boot-logo/{tree,display}`. Pre-edit copies are in `~/hackintosh/src/boot-logo/{pre,display-pre}`.
* New imports, all resolved against this machine's KCs with `kmutil libraries --undef-symbols`:
  * core: `IOService::getPlatform`;
  * display: `getPlatform`, `IOMemoryDescriptor::withPhysicalAddress`, `createMappingInTask`, `kernel_task`. The display kext declares kpi.mach and kpi.iokit, the same libraries XeGfxAccel uses for `kernel_task`.
* Hashes are in `SHA256SUMS`.

## Install (you): one change per boot, OCXE

1. `sudo bash install-boot-logo.sh kexts`. This installs both kexts and rebuilds only the Aux KC. With no flag set they are inert. Reboot to OCXE, then run `bash install-boot-logo.sh status`: shas efc001e2 / b58682cf, and no `fastboot` lines.
2. `bash install-boot-logo.sh fastboot 1` (OCXE boot-args 745 to 761 bytes, ocvalidate clean; tested on a scratch copy, where on/off gives a byte-identical file). Reboot. Expected: the ~1 s modeset blank is still there, but the logo stays up after it instead of black. `status` must show `kms: fastboot copy: ... in N us`.
3. `bash install-boot-logo.sh fastboot 3`. Reboot. Expected: no blank. `status` must show `committed fastboot readout ok: fastset` (or `unchanged`). If it shows `modeset`, i915's fuzzy compare refused the fastset; report the line.
4. `bash install-boot-logo.sh fastboot 7`. Reboot. Expected: no black frame at the first present either.

## Verify

* Watch the logo: no black and no flicker until the desktop appears.
* `bash install-boot-logo.sh status` prints this boot's fastboot, commit and first-present lines.
* Display, external monitors, brightness and sleep must behave as before: K3 setMode, X1/X3 and A1 all run after the boot commit, unchanged.

## Rollback

* Kill switch, no sudo: `bash install-boot-logo.sh fastboot off`, or boot the `OC` entry.
* Binaries: `sudo bash install-boot-logo.sh kexts-back` puts e5148648 / 148625e7 back from `/var/db/hp-boot-logo/` or the staged copies, then reboot.

## Risks and what is not proven

* **Fastset (bit 1) is untested on hardware.** i915's `intel_dp_initial_fastset_check` should pass: 270000 is a source rate, there is no DSC, and the DPCD rev is 1.1, so panel replay is unlikely. The final word belongs to `intel_pipe_config_compare(fastset)`. If the compare fails, the readout commit itself becomes a modeset, with firmware-read values equal to the old commit's. That gives the same blank as today, not a worse one.
* **Reading the GOP framebuffer:** on this MTL-class part, CPU access to stolen memory through a BAR can hang (`Wa_22018444074`). `pcode-stolen-access` = 1 here, and the kernel console writes this exact address all through boot to draw the progress bar, so reading it with the same WC type should be safe. That is not proven, which is why bit 0 is the first step alone. Copy time is logged and should be well under 1 s.
* **Other agents:** if another agent changes the installed core (suspend path) or XeGfxDisplay first, `kexts` refuses to install. Rebase patches 46/47 on their tree instead: 46 touches only `xg_display_hook.c` (K2 boot commit) and adds `xg_boot_console()` to `xg_kext.cpp`. XeGfxAccel is not touched.
* **Not checked:** whether IOGraphics' 1x logo and progress bar land at exactly boot.efi's 1x position. A small jump at the IOGraphics redraw would come from IOGraphics, not XeGfx.

## Update 12-17 03:0x: `xegfxfastboot=3` hung the boot (02:53). Fixed in core-fastboot2 (patch 49).

### What happened (kernel log 02:53:07-02:53:43)

* Bit 0 worked: `fastboot copy: console 1920x1200 rowbytes 7680 -> placeholder pitch 7680 in 250604 us`.
* The fastset itself was accepted: `committed fastboot readout ok: unchanged initial_fastset 1`.
* But that commit then took 10 s: `*ERROR* [CRTC:82:pipe A] flip_done timed out`, `commit fastboot readout -> 0 in 10006221 us`.
* Every later commit on pipe A waited 10 s the same way:
  * C1 cursor: `commit wait timed out`, 10003017 us (a normal boot takes 1510 us);
  * A1 setPlane 3840x2400: 10030795 us.

### Root cause (proven from source and log)

Our K1 overlay of `intel_modeset_setup.c` skips all of i915's sanitize step. That is the step where i915 runs `drm_crtc_vblank_reset()` and `intel_crtc_vblank_on()` for every pipe the firmware lit.
* The old full modeset turns vblank on itself, in crtc_enable, so it never noticed.
* A fastset never runs crtc_enable. Pipe A therefore never had vblank events: every flip_done waited the 10 s timeout, and plane updates ran without vblank evasion.

The white strips most likely came from plane, DBUF and watermark writes landing mid-frame. The two small logos (top-left and top-right) fit the 10 s stalls reordering the A1 setPlane. That setPlane set a 3840-wide source with pitch 15360 while head 4 still scanned the 1920x1200 pitch-7680 logo buffer: each panel row then shows buffer rows 2y and 2y+1 side by side, at half height. Both of these are inferred, not proven.

### Fix: patch 49, on efc001e2

Before the readout commit, the core does what sanitize does: `drm_crtc_vblank_reset` + `intel_crtc_vblank_on` on the firmware pipe. It then holds a vblank reference and checks that the vblank counter advances within 100 ms.
* No vblank within 100 ms: vblank is turned off again and the core takes the old full modeset.
* Commit fails, or takes more than 150 ms: the old full modeset follows as well (`kms: fastboot commit too slow`).
* Expected log: `kms: fastboot vblank on: pipe A counter X -> Y`, then a `committed fastboot readout ...` line.

### Build

| Item | sha256 | Notes |
|---|---|---|
| `core-fastboot2/XeGfx.kext` | `1d8268381c9b5a2bb781687ace106cb4ee71926bb8200e29d345a6f2a9b479ce` | Built twice, identical. Imports identical to efc001e2. |

Gates: e5148648, and `STOP46=1` rebuilds efc001e2. `bash build-core-fastboot.sh` stages core-fastboot2.

### Install and rollback (you, one per boot)

1. `sudo bash install-boot-logo.sh core2`. Reboot with no flag; nothing changes.
2. `bash install-boot-logo.sh fastboot 3`. Reboot, then run `status`. It must show `fastboot vblank on`, and the commit time must be far below 150 ms.

The script now refuses `fastboot 3` and `fastboot 7` unless core2 is installed.

Rollback: `fastboot off` (or the HP/OC entry), then `sudo bash install-boot-logo.sh core2-back`.

Note: XeGfxDisplay is now 1069dd38 (0.7.4, another agent's patch 48 on 0.7.3), so `kexts-back` refuses for the display. That is on purpose.

## Update 12-17 03:3x: core2 (1d826838) with `xegfxfastboot=3` stalled 30 s (03:18 boot). Fixed in core-fastboot3 (patch 50).

### What the log shows

* `fastboot vblank on: pipe A counter 1 -> 2`.
* The fastset commit still waited the 10 s flip_done timeout.
* The fallback modeset then waited another 2 x 10 s (`commit wait timed out` on the crtc and on plane 1A) for that stuck commit.
* The user saw white strips during the stall.

### Cause

* **Proven from source:** `gen8_de_irq_postinstall()` sets a pipe's DE interrupt enables (IER) only when i915 already counts that pipe's power domain as on. A full modeset sets them later through the power well's post_enable. Our K1 path never does either for pipe A.
* **Inferred:** at postinstall, pipe A's power domain was not yet counted, so its IER was never set. A single counter step fits the enable-time hardware frame-count read, not a real interrupt: one step is not proof of interrupts.
* **Consequence:** no vblank interrupt, so no flip_done. The plane, watermark and DBUF updates ran without vblank sync, which explains the strips.

### Fix: patch 50, on 1d826838

1. Before `vblank_on`, the core calls `gen8_irq_power_well_post_enable(BIT(pipe))`, the same call i915 makes when a pipe's power well comes up.
2. The vblank check now needs **2 counted interrupts within 100 ms**. Otherwise it turns vblank off again and does the full modeset, before any commit is made.
3. The fastset is its own commit:
   * check first; a modeset, or an encoder that refuses initial_fastset, means -EAGAIN and the old modeset;
   * then a **nonblocking** commit, with `flip_done` waited for at most 150 ms in real time;
   * on timeout, `flip_done` is completed by hand, so the fallback modeset does not wait 10 s on it.

Log line: `kms: fastboot commit fastset|unchanged: <rc>, flip_done in N us[; the full modeset instead]`.

`xegfxfastboot=1` (copy only) never touches vblank, interrupts or the commit path. That holds in every build: the copy runs before, and outside, the bit-1 branch.

### Build

| Item | sha256 | Notes |
|---|---|---|
| `core-fastboot3/XeGfx.kext` | `b2da453a6136aea0560157a2fa292d0910025b1f8d91cd0a0482bccdac5234ba` | Built twice, identical. Imports identical to 1d826838. |

Gates: e5148648, and `STOP49=1` rebuilds 1d826838.

### Install and rollback (you)

1. `sudo bash install-boot-logo.sh core3`, then reboot. `fastboot 1` can stay set.
2. `bash install-boot-logo.sh fastboot 3`, then reboot. `status` must show `fastboot vblank on: pipe A counter X -> Y` (Y >= X+2) and `fastboot commit unchanged|fastset: 0, flip_done in <50000 us`, with no `timed out` lines.

Rollback: `fastboot 1` or `fastboot off`, then `sudo bash install-boot-logo.sh core3-back`. The script refuses `fastboot 3` and `fastboot 7` unless core3 is installed.

### Remaining risk

If interrupts still do not arrive, the result is the old full-modeset boot (about 1 s blank) plus 100 ms. If the nonblocking commit still hangs after the 150 ms bound, its commit tail may still hold `hw_done`, and the fallback modeset could wait on it. Both are untested on hardware.

## Update 12-17 04:0x: core3 fell back at 152 ms (03:40 boot). core-fastboot4 (patch 51) moves the bound.

### What the log shows

* Interrupts are real now: `fastboot vblank on: pipe A counter 1 -> 3`.
* The fastset fell back: `fastboot commit unchanged: -60, flip_done in 152672 us`. -60 is ETIMEDOUT from our 150 ms cap.
* The fallback modeset took a normal 1085 ms. That modeset first waits for the previous commit's `hw_done`, so the fastset's commit tail must have finished promptly. This is inferred.

### Most likely cause (inferred, not measured)

* The cap counted from before `drm_atomic_check_only()` and `drm_atomic_nonblocking_commit()`.
* The nonblocking call pins the placeholder for scanout synchronously before it returns (`prepare_fb`). The placeholder is a 36.9 MB shmem object (3840x2400x4), so this means a cache-level change plus a GGTT bind.
* That work, together with the 150 ms copy just before it, could use up the whole budget while the panel still shows the firmware plane.

### Patch 51

* The 150 ms bound now starts when the commit is queued.
* A new log line splits the time: `kms: fastboot timing: check N us, prepare+queue N us, flip_done wait N us`.
* On a timeout, the line also says whether `hw_done` was signalled:
  * `hw_done yes` means the tail ran but the vblank event never came;
  * `hw_done no` means the commit tail had not run yet.

All other safety caps stay: the 2-interrupt check, the hand-completed `flip_done` on timeout, and the modeset fallback.

### Build

| Item | sha256 | Notes |
|---|---|---|
| `core-fastboot4/XeGfx.kext` | `47d5db74fe6061334cf381891e53172024ffd71c38f6fbd67d68a70c6be2f737` | Built twice, identical. Imports identical to b2da453a. |

Gates: e5148648, and `STOP50=1` rebuilds b2da453a.

### Install (you)

`sudo bash install-boot-logo.sh core4`, keep `fastboot 3`, then reboot. Run `status`; send the `fastboot timing` line if it still falls back.

Rollback: `sudo bash install-boot-logo.sh core4-back`.

## Update 12-17 04:1x: core4 still fell back (04:02 boot). core-fastboot5 (patch 52)

### What the log shows

* `fastboot timing: check 52 us, prepare+queue 2354 us, flip_done wait 151158 us (hw_done no ...)`.
* So the guess behind patch 51 was wrong: prepare costs only 2 ms.
* core4's "hw_done no" text was misleading. i915's commit tail signals `hw_done` only after `flip_done` (`intel_display.c:7844/7910`), so that line does not say whether the commit tail ran.

### Two suspects, both removed in patch 52

1. **The LUT reload sends the event a different way.** We set `color_mgmt_changed`, as `intel_initial_commit()` does. On a no-modeset commit that makes `intel_crtc_needs_vblank_work()` true, so the flip event is sent from a `drm_vblank_work` kthread item. The modeset path arms the event directly in `intel_pipe_update_end()`, and that is the path known to work at boot. Patch 52 drops `color_mgmt_changed`; the firmware LUT stays, and the K-colour path loads WindowServer's gamma later. Runtime colour commits through the vblank-work path do finish in about 10 ms, but those are blocking commits made after boot.
2. **The `i915_flip` workqueue never ran the work.** Our port had never used nonblocking i915 commits before this. Patch 52 waits 20 ms for flip_done. If `commit_work` is still only queued at that point (work state 2), it takes the work off the queue with `cancel_work()` and runs the commit tail on our own thread, exactly as a blocking commit does. If the work is already running, it keeps waiting up to the 150 ms bound. The 150 ms bound, the hand completion on timeout and the full-modeset fallback all stay.

The new log line says which case happened: `... flip_done wait N us; work state at 20 ms S[, tail run inline][; hw_done yes|no]`. Here 2 = queued, 3 = running, -1 = flip_done came within 20 ms.

### Build

| Item | sha256 | Notes |
|---|---|---|
| `core-fastboot5/XeGfx.kext` | `6eec95ee3fd063ab74c1de43dba7f3e117a9ffdef7b28ee39572113dbddbd615` | Built twice, identical. Imports identical to 47d5db74. |

Gates: e5148648, and `STOP51=1` rebuilds 47d5db74.

### Install (you)

`sudo bash install-boot-logo.sh core5`, keep `fastboot 3`, then reboot and run `status`.

Expected: `fastboot commit unchanged: 0, flip_done in` under 50 ms, and no modeset line after it. If it still falls back, send the `fastboot timing` line.

Rollback: `sudo bash install-boot-logo.sh core5-back`.

## Update 12-17 05:0x: core5 still fell back (04:55 boot). Cause found in source: DSB. core-fastboot6 (patch 53)

### What the log shows

`work state at 20 ms 3; hw_done no`. The commit tail was running at 20 ms and never got as far as flip_done.

### Cause (proven from source; not yet confirmed on hardware)

* Our fastset commit only swaps the plane: no modeset, no fastset, no scaler.
* For exactly that kind of commit, `intel_atomic_dsb_finish()` sets `use_dsb`. The register writes then go through the Display State Buffer engine, and `intel_update_crtc()` hands the flip event to `crtc->dsb_event`.
* That event is sent only from `intel_dsb_irq_handler()`, when the DSB engine raises its interrupt.
* No other commit in this port takes the DSB path: K2 and K3 are modesets, and the cursor is a legacy update. So the path is untested here, and on this hardware its event never arrived.
* The two white strips in the earlier `=3` boots most likely came from the DSB engine's plane writes. This is inferred.

### Fix: patch 53

* The fastboot commit sets i915's `enable_dsb` parameter to false, and restores it afterwards on every path.
* With DSB off, `intel_dsb_prepare()` returns NULL and the commit uses vblank evasion, MMIO writes and `intel_crtc_arm_vblank_event()`: the path every other commit in this port uses.
* Every earlier safety limit stays: 2 interrupts in 100 ms, 20 ms inline tail, 150 ms bound, hand completion on timeout, full-modeset fallback.
* The timing line now ends with `use_dsb N`. It must be 0.

### Build

| Item | sha256 | Notes |
|---|---|---|
| `core-fastboot6/XeGfx.kext` | `7b0a69659e5ab8551c3a55d60b25b2395bb66ee4eee2048ef2a56a0ac8c72bda` | Built twice, identical. Imports identical to 6eec95ee. |

Gates: e5148648, and `STOP52=1` rebuilds 6eec95ee.

### Install (you)

`sudo bash install-boot-logo.sh core6`, keep `fastboot 3`, then reboot and run `status`.

Expected: `fastboot commit unchanged: 0, flip_done in` under 50 ms, `use_dsb 0`, no modeset line after it, and no white strips.

Rollback: `sudo bash install-boot-logo.sh core6-back`.
