# shutdown-fast-20261215: faster WindowServer exit at shutdown (staged, NOT installed)

XeGfx core **406bd940** = the running core **216c87ee** (core-idrfix + video patches 03/05) + `patches/06-xegfx-fastclose.patch`.
Gated by NVRAM `xegfx-fastclose` (4-byte 1). Default off: without the key the new code path is never taken.

## Root cause (evidence)

* `shutdown_stall_2026-12-15-152824` (spindump -i, `evidence/stall-152824-excerpt.txt`): WindowServer [204] is a zombie
  in its process exit for 45 of 101 samples (after launchd's 2 s threshold), all inside XeGfx:
  `xg_fd_d_close -> xg_fd_dev_close -> linux_file_close -> drm_release_noglobal -> drm_file_free (postclose, inlined)
  -> __i915_gem_free_objects -> __i915_gem_free_object -> linux_file_free -> xg_vm_object_destroy -> xg_vm_run_destroy
  -> xg_vm_x_release`. mediaanalysisd's exit shows the same path (10 samples).
* Cost: every shmem page of a GEM object is its own 4 KiB `IOBufferMemoryDescriptor` (`xg_vm_run_alloc`,
  shim/src/fbsd/xg_vm.c), so freeing WindowServer's buffers = one IOKit release per page.
* Why it is on the exiting thread: upstream `i915_driver_postclose()` ends with
  `i915_gem_flush_free_objects()` ("catch up with all the deferred frees from this client"). The objects were already
  put on `mm.free_list` and `mm.free_work` was already queued by `i915_gem_free_object()`; the flush only moves the
  work onto the closing thread (upstream comment: a crude memory throttle).
* `shutdown_stall_2026-12-15-155702` (`evidence/stall-155702-excerpt.txt`) is a **different** stall: WindowServer is
  already gone; pid 754 (an app, binary unnamed in the report) crashed inside `exit()` (TLV finalizer -> `free`) and
  is suspended while ReportCrash writes its report. No XeGfx frame. Not fixable in XeGfx.

## The change (patch 06, two files)

1. `gpu/xkpi/src/i915/i915_driver.c`: drm-kmod's file, moved unmodified into the overlay first (gate B: the build is
   still byte-identical 216c87ee), then `i915_driver_postclose()`: with tunable `xegfx.fastclose=1` it queues
   `mm.free_work` and returns instead of calling `i915_gem_flush_free_objects()`. Read once, logged once
   (`XeGfx: fastclose: client objects freed by mm.free_work`). `exclude.txt` drops the drm-kmod copy.
2. `gpu/xegfx/shim/src/xnu/xg_kext.cpp` `_start`: NVRAM `xegfx-fastclose` == 1 appends ` xegfx.fastclose=1` to `xg_env`
   and logs `XeGfx: fastclose armed by NVRAM xegfx-fastclose=1`.

Why not the other ideas:
* *Skip frees at shutdown*: the kernel learns about shutdown too late. IOPMrootDomain's `kPowerEventSystemShutdown`
  (kernel log `PMRD: power event 4` at 15:56:55.73, ~1 s before the stall) only sets a private flag;
  `kIOMessageSystemWillPowerOff`/`systemWillShutdown`/`IOPMRootDomainGetWillShutdown` arrive at `reboot()`, after launchd
  has already waited for WindowServer. A leak-at-shutdown flag would need private symbols and still miss the window.
* *Batch the per-page IOKit buffers*: touches the VM shim's allocator (every GEM page, GTT, kmem), large blast radius.
* *Defer*: is what upstream already does for every non-close free; patch 06 only drops the synchronous catch-up.

Memory: nothing is skipped, the same objects are freed by the same code, on the `i915->wq` worker (ordered; its other
users are vm/context release work only). Throttling stays: `i915_gem_create` still flushes the free list on every new
object, so a client that allocates right away frees the backlog itself. Process exit of userptr (X5) objects: the
release is the same IOKit `complete()/release()` that `GEM_CLOSE` already runs from the worker today.

## Proven / speculative

* **Proven (offline):** gate A (fresh copy rebuilds 216c87ee), gate B (overlay move keeps 216c87ee), patched build
  twice -> 406bd940 both times; undefined symbols identical to 216c87ee; symbol diff = `_xg_fastclose` + one renumbered
  `__log_once` static; Info.plist identical (version 0.0.44, as 216c87ee); install-video-system.sh core markers pass;
  disassembly: `i915_driver_postclose` calls `getenv_int`, `linux_queue_work_on`, and still `i915_gem_flush_free_objects` on the default path.
* **Proven (reports):** the stall path above (152824); 155702 is unrelated (app crash in exit).
* **Speculative:** how much shorter shutdown gets. WindowServer's exit should drop from ~0.5-2 s to milliseconds; the
  free work still runs (on the worker) while launchd proceeds, and the 155702-type stall (an app crashing on exit) stays.
* **Not tested on hardware.**

## Install (user runs sudo; one change per boot)

```
cd ~/hackintosh/usb/shutdown-fast-20261215
bash install-shutdown-fast.sh status
sudo bash install-shutdown-fast.sh core          # 406bd940 via install-video-system.sh core (Aux KC rebuild); reboot
#   check: normal boot, GPU/video as before (no key yet = behaves as 216c87ee)
sudo bash install-shutdown-fast.sh nvram on      # NVRAM xegfx-fastclose = 1; reboot
```

## Verify

* `bash install-shutdown-fast.sh status`: running core UUID `770269A2-1E00-3399-B708-DEE8B33793D0`, NVRAM key, and the
  boot log lines `XeGfx: fastclose armed ...`; after the first GPU client closes, `... fastclose: client objects freed by mm.free_work`.
* Use normally (log out/in, quit GPU apps): no hangs, `vm_stat`/Activity Monitor memory returns after apps quit.
* Shut down; next boot: newest `/Library/Logs/DiagnosticReports/shutdown_stall_*` (if any):
  `spindump -i <file> -o /tmp/s.txt; grep -n "xg_vm_x_release\|__i915_gem_free_objects" /tmp/s.txt` should show no
  WindowServer frames (worker frames in kernel_task are fine).

## Rollback

* Key only: `sudo bash install-shutdown-fast.sh nvram off`, reboot (406bd940 then = 216c87ee behaviour).
* Core: `sudo bash install-shutdown-fast.sh core-restore` (puts 216c87ee from usb/video-prores-mp4v-20261215 back,
  deletes the key), reboot. The previous video-system core is also saved in `/var/db/hp-xegfx-shutdown-fast/`.
* Boot failure: OpenCore SAFE / OCGOP entry, then core-restore.

## Rebuild

`bash build-core.sh` (source tree: `~/hackintosh/src/video-prores-mp4v/core/NvGfx-idrfix-prores`, copied to
`~/hackintosh/src/shutdown-fast/NvGfx-shutdown`; SDK MacOSX15.4; uses
`usb/arc-xegfx/video/core-idrfix/build-idrfix.sh` for compile+link, `~/src/xe-src` for drm-kmod and firmware).
