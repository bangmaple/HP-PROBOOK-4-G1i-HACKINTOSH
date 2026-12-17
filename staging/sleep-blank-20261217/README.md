# sleep-blank-20261217: panel backlight dark at once on Apple menu > Sleep

> **Update 12-17: core9 replaces core8.** Another agent staged a different "core8" (RC6, 5a2e48a9, sleep-deep-review-20261217) on the same core7. Both are merged into **core9 `3f5d9820f5b597a87c0157d21e7be9638eb668ed7030e5e8eee9575554274fb1`** = core7 fd237f57 + patch 55 (RC6, theirs, unchanged; opt-in `xegfxs2idlerc6=1`) + patch 56 (this kit's backlight dark, formerly 55). The display patch is renumbered 57; XeGfxDisplay a2df8e78 is unchanged.
>
> * **Build:** `bash build-core9.sh`. Gate 1 rebuilds fd237f57, gate 2 rebuilds their 5a2e48a9, then + 56, built twice with identical results. Imports are identical to core7 and resolve with `kmutil`.
> * **Installers:** `install-sleep-blank.sh kexts` and `../sleep-deep-review-20261217/install-rc6.sh core` both install core9 now. Neither installs either core8 (5394b283 or 5a2e48a9); if one is found installed, it is replaced by core9.
> * **Below:** read "core8 5394b283" in the text below as core9. Both boot-args stay independent: `xegfxslpblank` (B3, default on) and `xegfxs2idlerc6` (RC6, default off).


Nothing is installed. This folder holds builds only.

## What the logs show (today's sleeps, core fd237f57 / XeGfxDisplay 0.7.4 1069dd38)

Example, 05:48 to 05:49:

| Time | Event |
|---|---|
| 05:48:40.470 | `PMRD: sleep reason Software Sleep` |
| 05:48:40.471 | `B1 backlight 5%` (AppleBacklightDisplay's power path, same millisecond) |
| 05:48:40.538 | `B1 backlight 26%` (70 ms later; relit) |
| 05:48:41.179 | `System sleep prevented by kPMCPUAssertion` |
| 05:48:41 to 05:48:44 | more `B1 26%` |
| 05:49:04 | Software Sleep again: 5 %, then 26 %, then "prevented" |
| 05:49:06 | Clamshell Sleep: prevented |
| 05:49:19.510 | Software Sleep |
| 05:49:21.350 | `pm: suspended` (i915 turns the panel off here) |
| 05:49:21.363 | `PMRD: System Sleep` |

The same pattern shows at 04:12 and 04:16. Findings:

1. **Proven from source:** the panel never goes dark before i915's own suspend. B1 clamps every request below 5 % up to 5 % (`kXeGfxMinBacklight`), including AppleBacklightDisplay's "off" (`brightness` 0). The core's `intel_backlight_set_acpi()` never goes below the panel minimum either.
2. **Proven from the log:** the power path's 5 % comes in the same millisecond as "sleep reason". That is the earliest signal there is. But something relights the panel to 26 % about 70 ms later. Which key it comes from (`brightness` > 1 or CoreBrightness `linear-brightness`) is **not logged by 0.7.4**; this build logs it.
3. Sleep is often *prevented* (`kPMCPUAssertion`) and retried 15 to 40 s later. Until the real sleep, the panel stays lit at the user level the whole time. On the user's "Sleep" click, the gap from the click to the panel going dark is therefore 2 s or more, sometimes much longer.

## Fix

### B3, in two parts

**Core 5394b283** (patch 55, on core7 fd237f57):
* KAPI backlight entry, `set_percent` = -3 (`XG_KMS_BACKLIGHT_OFF`): PWM duty 0 now, written through `intel_backlight_set_pwm_level()` (invert-aware).
* The level and the enable bit are **kept**, and nothing is saved.
* The next brightness write is never skipped as "unchanged" while dark, and dark is cleared at every resume (i915's resume relights at the saved level).
* Log: `B3 backlight dark (PWM 0, level N kept)`.
* An older XeGfxDisplay never sends -3, so the core changes nothing for it. An older core treats -3 as a read.

**XeGfxDisplay 0.7.5 a2df8e78** (patch 56, on 0.7.4 1069dd38). Default on; boot-arg `xegfxslpblank=0` turns it off.
* **Display off:** power-path `brightness` 0 (display off) makes the panel dark at once, instead of the 5 % floor.
* **Sleep entry:** a priority sleep/wake interest makes the panel dark at `kIOMessageSystemWillSleep`. That covers sleeps where the display never got an "off".
* **While dark:**
  * `linear-brightness` changes are remembered and still fed to B2's debounced NVRAM save, so the user level is kept and 0 is never saved. They are not applied, so nothing relights a panel that is about to sleep.
  * `brightness` 1 (dim) is ignored.
  * A power-path "on" (`brightness` > 1) relights at the user level.
  * At `kIOMessageSystemWillPowerOn` / `HasPoweredOn`, dark is cleared, because i915 already relit the panel.
* **Logging:** every power-path `brightness` value is logged (`B3: power path brightness N`, which is rare). The next sleep shows exactly which signal relit the panel at +70 ms.

## Builds (reproducible, gates first)

| Item | sha256 | Base / gate |
|---|---|---|
| `core8/XeGfx.kext` | `5394b283342c130946d661c6ebde24ee2b913d30490e0faae3ec964c6961ef61` | x6b-core + 44..53 + tc-cold 54 rebuilds **fd237f57**, then + 55. Built twice, identical. Imports identical to core7. |
| `display-sleepblank/XeGfxDisplay.kext` 0.7.5 | `a2df8e7857ba20f6e306a14a4d7e6ef880ff84b774bd007b620280ade9c7781c` | display-info + 08 28 30 38 39 47 48 rebuilds **1069dd38**, then + 56. Built twice, identical, no warnings. |

* The display kext has one new import, `_registerPrioritySleepWakeInterest` (kpi.iokit). `kmutil libraries --undef-symbols` resolves everything for both kexts.
* Commands: `bash build-core8.sh` and `bash build-display-sleepblank.sh` (each accepts `--gate`).
* Trees: `~/hackintosh/src/sleep-blank/{tree,display}`. The display pre-edit copy is in `display/pre`.

## Install (you)

1. `sudo bash install-sleep-blank.sh kexts`. This installs both kexts and rebuilds only the Aux KC. Reboot to OCXE.
2. Apple menu > Sleep. The panel should go black within about 0.1 s of the click.
3. Wake. The panel should come back at your level. Then run `bash install-sleep-blank.sh status`.

The status output should contain:
* `sleep reason Software Sleep`, followed by `B3: power path brightness 0`, `B3: display off -> backlight dark` and `B3 backlight dark (PWM 0 ...)`, within milliseconds;
* or `B3: system will sleep -> backlight dark`;
* no `B1 backlight 26%` until wake;
* and, after the sleep, `B3: wake -> dark cleared`, then the user level.

If the panel still relights at +70 ms, send the `B3: power path brightness` lines.

Other checks:
* Display idle sleep (energy settings) now goes black instead of 5 %. Moving the mouse brings it back at your level.
* A sleep that is then prevented (`kPMCPUAssertion`) keeps the panel dark until macOS turns the display back on (power-path "on").

## Rollback

* Kill switch, no sudo: `bash install-sleep-blank.sh off` (adds `xegfxslpblank=0`; 876 to 892 bytes, ocvalidate clean, on/off byte-identical on a scratch copy). Reboot.
* Binaries: `sudo bash install-sleep-blank.sh kexts-back` puts core7 fd237f57 and 0.7.4 1069dd38 back. Reboot.

## Risks and what is not proven

* **Not run on hardware.** PWM 0 is assumed to mean dark on this panel. The log reads `min 452 max 19200` in PWM units: native PWM, not DPCD/AUX backlight. If the panel uses AUX brightness, the PWM write does nothing visible, and the log still says dark.
* **The enable bit stays on,** to avoid i915's full backlight disable/enable sequencing outside a modeset. Only the duty goes to 0. The panel power itself still goes off at i915 suspend, as before.
* **If macOS never sends a power-path "on" after a display-off without a wake,** the panel would stay dark until the next brightness key. Expected macOS behaviour is that a display wake always sends "on". The log will show it.
* **What relit the panel at +70 ms is unknown.** If it is a power-path `brightness` > 1 (display "on"), B3 follows it and the panel relights, as before; the next log will tell. In that case the fix is to hold dark from "sleep reason" until the wake or until sleep is cancelled.

## 12-17 21:0x: core10 0ccf195f = core9 + patch 57 (M_NOWAIT never blocks)
- Panic 12-17 20:54 (WindowServer): "thread_invoke: preemption_level 1 ... blocking while holding a spinlock",
  i915_gem_execbuffer2 -> eb_submit -> i915_active_add_request -> uma_zalloc_arg -> malloc -> IOMalloc -> kalloc slept.
- The N-237 M_NOWAIT reserve fell through to IOMalloc on a miss: debug.xegfx_mem showed 17132 misses in 6 min.
- Patch 57 (patches/57-xegfx-core-nowait-noblock.patch, shim xg_mem.c only): M_NOWAIT miss or >4 KiB uses OSMalloc_noblock
  (kpi.libkern, never sleeps; freed with OSFree, header pool 0xffff) or returns NULL; reserve 1024 cap / 384 low.
  debug.xegfx_mem now also shows "noblock N, failed N".
- Build: tree ~/hackintosh/src/sleep-blank/tree10 (cp of tree9 + 57), build-idrfix-x6b.sh twice -> identical 0ccf195f;
  gate: tree9 still rebuilds 3f5d9820. Imports = core9 + _OSMalloc_Tagalloc/_OSMalloc_noblock/_OSFree (resolve to kpi.libkern).
- Install (user): sudo bash install-core10.sh install ; rollback: sudo bash install-core10.sh rollback.
- Final core10 0ccf195f: also xg_mem_init() in shim stage 1 (reserve + noblock tag before any driver code), so M_NOWAIT never
  reaches IOMalloc at all (reserve -> OSMalloc_noblock -> NULL, the GFP_ATOMIC contract). xg_init.c recompiled. Built twice, identical.

## 12-17 21:2x: core11 6234cba0 = core10 + patch 58 (root cause of the 20:54 panic)
- core10 alone traded the panic for failures: noblock failed 16x -> execbuf -ENOMEM -> WindowServer CoreDisplay assert
  (RunGPUDisplayPipe) 3x after login (21:16:49/51/52), back to the login screen twice.
- Root cause: drm-kmod i915_active.c active_instance() allocates its node with GFP_ATOMIC *under* spin_lock_irq(tree_lock)
  ("XXX: We should preallocate this ... but we cannot call into fs_reclaim() anyway"). Callers hold the timeline mutex, so the
  context may sleep; GFP_ATOMIC was only a Linux reclaim-recursion workaround. Patch 58 (overlay gpu/xkpi/src/i915/i915_active.c,
  exclude.txt entry) allocates with GFP_KERNEL before taking tree_lock and frees it if another thread inserted the node.
- Built twice identical 6234cba0, imports = core10. Install: sudo bash install-core11.sh install (accepts core9 or core10 installed).
- core9L 22c0b470 (diag): core9 + 'XEGFX nowait miss size N chain ...' once per call chain (offsets from malloc). sudo bash install-core9L.sh install ; rollback -> core9.

## 12-17 21:5x: core13 48f31909 = core9 + patch 58 + patch 59 (replaces core10/core11)
- core9L chain log (19 chains in 5 min): only i915_active_add_request allocates M_NOWAIT under a spinlock (fixed by 58).
  All other misses come from the shim VM layer (xg_vm_run_alloc, vm_page_alloc_noobj_contig_domain, xg_vm_alloc_obj,
  kmem_alloc_contig, get_user_pages_fast) under sleepable locks (shim mtx/sx/rw sleep via assert_wait; only MTX_SPIN spins).
  core10/11 made those fail (NULL) -> GEM -ENOMEM -> WindowServer CoreDisplay aborts; that is why core10/11 broke the desktop.
- Patch 59: on a reserve miss, M_NOWAIT uses IOMalloc when preemption_enabled() && !ml_at_interrupt_context() (thread may
  sleep), else OSMalloc_noblock (never sleeps), NULL only if that is empty. Reserve sizes back to core9 (512/128).
- Built twice identical; tree9 still rebuilds 3f5d9820. Install: sudo bash install-core13.sh install (accepts core9/core9L).
