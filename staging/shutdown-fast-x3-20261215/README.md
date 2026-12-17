# shutdown-fast-x3-20261215: shutdown stall fix merged onto the installed X3 core (staged, NOT installed)

XeGfx core **afac5f62** (UUID 3E28C9E4-5D5D-37ED-A10D-42A0F4517751) = the **installed** core **2edff6a7** (X3 rev 1,
UUID 3771DCB0) + `patches/20-xegfx-core-fastclose.patch`. Patch 20 is shutdown-fast-20261215's patch 06, rebased. The
changed lines are the same; only the hunk offsets differ. It is gated by NVRAM `xegfx-fastclose` (4-byte 1). Without
the key, the new code path is never taken. Optional variant: **aa631f7b** (UUID C33CB259) = the staged X3 rev 2 core
c208c250 + the same patch 20, in `core-rev2/`.

This replaces `usb/shutdown-fast-20261215` (406bd940). That build was based on 216c87ee and no longer matches the
running X2/X3 cores. Do not install 406bd940.

## Evidence: all 21 shutdown_stall reports of 12-15

The reports were converted with `spindump -i`. XeGfx frames were symbolicated with the matching core binary for each
report, matched by UUID (`tools/stall-sym.py`, output in `evidence/stall-xegfx-frames-20261215.txt`). In every report,
sampling starts 2 s after launchd's shutdown stall threshold and runs for 1 s (101 samples).

| reports | core | what launchd waits for |
|---|---|---|
| 001137, 102810, 142501, 152824, 163943, 165911, 171154, 180727, 181925, 185227, 200212, 201212, 202216, 202738, 213939 (15) | 166DC0E9, AF2D83F0, 1E77768F, 216c87ee, 5b1869b3, **2edff6a7** | **WindowServer (zombie, exiting)** inside XeGfx: `xg_fd_d_close -> xg_fd_dev_close -> linux_file_close -> drm_release_noglobal -> drm_file_free -> (postclose, tail call) i915_gem_flush_free_objects -> __i915_gem_free_objects -> __i915_gem_free_object -> linux_file_free -> xg_vm_object_destroy -> xg_vm_run_destroy -> xg_vm_x_release` (IOBufferMemoryDescriptor release per 4 KiB page). Threads are *running* (CPU-bound), not deadlocked. WS still exiting after 2 s + 1-98 samples (213939: 35, 202738: 15, 202216: 42, 201212: 98, 185227: 80). In 001137/102810/171154/185227/201212 the same path also holds Dock, Spotlight, ControlCenter, iconservicesagent, iStat, VTDecoderXPCService, loginwindow, and mediaanalysisd/WallpaperAerials via `XeGfxResident::callPlatformFunction -> xg_fd_remote_close`, all in parallel, with krwlock contention between them. |
| 023013, 032834, 034903 (3, early morning, cores EA0FA3B4/AF2D83F0) | old | A different stall. WindowServer is alive, in `CGXRestartSessionWorkspace`, blocked by a turnstile on kernel_task's **IOGraphicsSystem** thread. That thread is spinning in IOAcceleratorFamily2 (+313904) above XeGfxAccel (`evidence/stall-023013-IOGraphicsSystem.txt`). It does not occur after 03:49 (later accel/core builds). Not addressed here. |
| 155702, 173558 | - | WindowServer has already exited. Apps are crashing in exit or zombie (pid 754 TLV finalizer, RustDesk, AlDente helper), and ReportCrash is busy. No kext frames. |
| 182844 | - | Nothing is blocking. launchd only waits on spindump (a benign threshold hit). |

The kext name was searched for in every report: **no frame from ForbiddenItlwm, VoodooHDA, IntelHybridCores,
S0ixStandby, SMC\*/VirtualSMC or IntelNPUPoL** appears in any stack. Boot-KC kexts are named in spindump frames (apfs,
IO80211Family and AppleSMC appear by name), so their absence is real. The only kext on a blocking path is the XeGfx core.

## Root cause

* **Proven (stacks):** at shutdown, every GPU client's process exit closes its DRM fd. `i915_driver_postclose()` then
  calls `i915_gem_flush_free_objects()` synchronously on the exiting thread. Upstream's comment calls this a crude
  memory throttle. In XeGfx every shmem page of a GEM object is its own 4 KiB IOKit buffer, so freeing WindowServer's
  ~1.3 GB footprint means hundreds of thousands of IOKit releases. launchd waits for these exits, which produces the
  stall.
* **Proven (disassembly of installed 2edff6a7):** `_i915_driver_postclose` ends in `jmp _i915_gem_flush_free_objects`
  (a tail call). So postclose is a real separate function, called through `driver->postclose`, and the overlay change
  takes effect. It is not inlined into drm_file_free.
* Not ForbiddenItlwm/teardown, not audio, not SMC.

## The change (patch 20)

The change is identical to shutdown-fast-20261215 patch 06. Read its README for the full rationale.

* `gpu/xkpi/src/i915/i915_driver.c`: drm-kmod's file is copied unmodified into the overlay first (gate 3 proves the
  build is still 2edff6a7), and `exclude.txt` drops the drm-kmod copy. Then, with tunable `xegfx.fastclose=1`,
  postclose calls `queue_work(i915->wq, &mm.free_work)` and returns, instead of flushing on the exiting thread. It
  logs `XeGfx: fastclose: client objects freed by mm.free_work` once.
* `xg_kext.cpp` `_start`: NVRAM `xegfx-fastclose` == 1 appends ` xegfx.fastclose=1` to `xg_env` and logs
  `XeGfx: fastclose armed by NVRAM xegfx-fastclose=1`.
* **Nothing is skipped.** The same objects are freed by the same code, on the ordered i915 worker.
  `i915_gem_create` still flushes on every new object. System sleep still drains them: `i915_gem_suspend_prepare`
  and `i915_drm_suspend` call `i915_gem_drain_freed_objects`.
* At power-off/restart XeGfx has no shutdown hook: `xg_pm` handles only sleep/wake messages. So the kernel does not
  wait for the worker, and the remaining frees die with RAM.

## Reproducible build (`build-core.sh`; `X3REV=2 bash build-core.sh` for the rev 2 variant)

| gate | tree | sha256 |
|---|---|---|
| 1 | copy of `src/idrfix/NvGfx-idrfix` + video 03 + 05 + extdisp-extend X2 06 | 5b1869b3... (extdisp-fix core) ✔ |
| 2 | + `patches/07-xegfx-core-x3-extend-rev1.patch` | **2edff6a7...** (= the installed core, byte-identical) ✔ |
| 3 | + drm-kmod `i915_driver.c` moved unmodified into the overlay | 2edff6a7... ✔ |
| - | + `patches/20`, built twice (i915_driver.o deleted between the two builds) | **afac5f62ea8bf15288d154dd96e1075974b477eb301cd2d600b7aca693e94530** both times; a second run from a wiped tree gives the same |
| rev2 | gate 2 with extdisp-extend `patches/07` (rev 2) -> c208c250 ✔, + 20 | aa631f7b9a159373f0cb158c2d7bd1c593d0d473d6742f108c2abbce5238714c (twice) |

**Patch 07 rev 1 was reconstructed.** The extdisp-extend dir only kept rev 2 of patch 07. The installed 2edff6a7 was
built from rev 1, which is rev 2 without the 30 s mirror-fallback watchdog: the `X3 fallback` comment, the
`xg_x3_watch_fn` delayed work, and its scheduling after `xg_display_ext_nub_publish()`. Removing exactly those lines
rebuilds 2edff6a7 byte for byte, so this is the installed source. The intermediate files are in
`~/hackintosh/src/shutdown-fast-merge/pa` (base/rev1 file pairs) and `pa2` (fastclose rebase).

Checks against the installed 2edff6a7:
* Undefined symbols are identical.
* The symbol diff is `+_xg_fastclose` plus one renumbered `__log_once` static.
* Info.plist and the firmware Resources are identical, and the version stays 0.0.44.
* `codesign -v` passes.
* All `install-video-system.sh core` markers and the X2/X3 markers are present.
* Disassembly of `_i915_driver_postclose`: `getenv_int`, `linux_queue_work_on`, and `i915_gem_flush_free_objects` on
  the default path.

## Install (you, sudo; one change per boot)

```
cd ~/hackintosh/usb/shutdown-fast-x3-20261215
bash install-shutdown-fast-x3.sh status
sudo bash install-shutdown-fast-x3.sh core        # afac5f62 via arc-xegfx/install-video-system.sh core (Aux KC only); reboot
#   check: normal boot, display/HDMI/video exactly as before (no key = 2edff6a7 behaviour)
sudo bash install-shutdown-fast-x3.sh nvram on    # NVRAM xegfx-fastclose = 1; reboot
```
Use `core-rev2` in place of `core` only if you want the X3 rev 2 mirror fallback at the same time. That is two changes
in one boot, so it is not recommended.

## Verify

* `bash install-shutdown-fast-x3.sh status` shows the running core 3E28C9E4 (afac5f62) and the key = 01000000. The
  boot log shows `XeGfx: fastclose armed ...`, and after the first GPU client quits, `... fastclose: client objects
  freed by mm.free_work`.
* Normal use (quit GPU apps, log out/in): memory comes back (vm_stat / Activity Monitor), with no hangs.
* Shut down or restart. If a new `/Library/Logs/DiagnosticReports/shutdown_stall_*` still appears:
  `spindump -i <file> -o /tmp/s.txt; grep -n "WindowServer\|xg_fd_d_close" /tmp/s.txt`. WindowServer should no longer
  be listed as a zombie in XeGfx frames. Kernel_task worker frames in `__i915_gem_free_objects` are expected and fine.

## Rollback

* Key only: `sudo bash install-shutdown-fast-x3.sh nvram off`, then reboot. afac5f62 then behaves exactly like
  2edff6a7.
* Core: `sudo bash install-shutdown-fast-x3.sh core-restore` reinstalls 2edff6a7 from `rollback/` (a copy of
  `arc-xegfx/video-system/core` as installed today), deletes the key, and rebuilds the Aux KC. Reboot. The previous
  video-system core is also saved in `/var/db/hp-xegfx-shutdown-fast-x3/`.
* Boot failure: use the OpenCore SAFE / OCGOP entry, or clear the key from the OC NVRAM reset or Recovery
  (`nvram -d xegfx-fastclose`), then run core-restore.

## Proven / speculative / risks

* **Proven:** the stall path (15/21 reports, every core of the day, including the installed 2edff6a7). The fix point is
  reached (disassembly). The build is reproducible and byte-identical to the installed core except for the change.
* **Speculative:** how much shorter shutdown gets. WindowServer's exit should drop from about 2-3+ s to milliseconds.
  The frees then run on one ordered kernel worker while launchd proceeds. The 155702/173558 type of stall (an app
  crashing in exit) and the old IOGraphicsSystem spin stay. **Not tested on hardware.**
* **Risks:**
  * The worker runs the frees serially on `i915->wq`. That workqueue is shared with vm/context release work, so a large
    backlog can delay it briefly after a big app quits.
  * Memory comes back a bit later after an app quits, unless the next `GEM_CREATE` flushes it.
  * Sleep right after quitting a big GPU app takes longer, because the drain happens at suspend.
  * The extdisp-extend installer's `core` step refuses a core it does not know, including afac5f62/aa631f7b. To go
    to X3 rev 2 later, use `install-shutdown-fast-x3.sh core-rev2`, or core-restore first.
  * Any future core (new X3 revs) must carry patch 20, or the fastclose is lost. Apply patch 20 last: it only touches
    `xg_kext.cpp` `_start` and the overlay `i915_driver.c`.
