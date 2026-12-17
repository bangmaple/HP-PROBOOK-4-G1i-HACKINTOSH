# syncobj-fix-20261215: libdrm destroyed syncobjs on the wrong DRM file (source of the "idr_remove: item 1 not allocated" events)

NOT INSTALLED. Staged 2026-12-15. One file: `/Library/GPUBundles/xemtl/libdrm.2.dylib` 536e644b -> **8cf9deae**.

## Root cause (proven)
`xf86drm_xegfx.c` (XeGfx libdrm, camfix build 536e644b) emulates sync_file/syncobj fds with pipe "stand-ins" and keeps a
table entry `{stand-in fd, drm_fd NUMBER, syncobj handle}`. When a stand-in is found closed, `drop()` destroys the
syncobj with `SYNCOBJ_DESTROY(entry.drm_fd, handle)`. It never checks that `drm_fd` is still the DRM open that made the
syncobj. A Vulkan device destroy (intelxeav1 "last session gone - Vulkan device destroyed", the venc probe, ...)
closes its DRM fd; the next device's `open(/dev/dri/renderD128)` gets the same fd number; the next sync-file export or
stand-in lookup drops the stale entry and destroys the old handle on the NEW file:
- if the new file has no such handle: kernel `idr_remove: item 1 not allocated` (panic 12-15 04:51 before core-idrfix,
  now EINVAL + log line);
- if it has one: a LIVE syncobj of the new Vulkan device is destroyed silently (stalefd shows this every time).

Evidence
- Kernel log thread ids = the user thread that made the ioctl: 14:25:57.157 `kernel[0:d49]` = RustDesk[546] thread
  d49, 19 ms after its `intelxeav1: last session gone - Vulkan device destroyed` (57.138) and before the next device
  (57.187), same thread; 14:26:05.903 `kernel[0:1697]` = WallpaperAerialsExtension[696] thread 1697, in the new device's
  probe ioctls (inst 784: GEM_USERPTR / GETPARAM / CONTEXT_SETPARAM at the same ms). Always "item 1", always a fresh
  DRM open right after another one was closed. (The kernel line is capped at 8 per boot, so "8-9 per boot" is a floor.)
- Not ANV, not libintelxeav1dec: with ONLY libdrm swapped (DYLD_LIBRARY_PATH, nothing else changed) the bad destroys
  go from 9/10 loops to 0 (table below). ANV and the decoder close their fds correctly; libdrm reuses the number.
- Reproduced without Vulkan: `test/stalefd` (open A, export a sync_file, close both, open B = same number, export on B).

| test (this boot, core-idrfix, nothing installed) | libdrm 536e644b (installed) | libdrm 8cf9deae (staged) |
|---|---|---|
| stalefd 20 cycles: live syncobjs of the new file destroyed | 11 (+10 EINVAL) | 0 (0 EINVAL) |
| decloop 10 HW HEVC sessions (= 10 Vulkan decode device create/destroy) | 9 EINVAL | 0 |
| decloop 40 | 39 EINVAL, 1 EBADF | 0, 0 |
| vtcheck2-default -metal (H.264/HEVC/JPEG enc+dec) | 12 EINVAL | 0, all HW=YES |
| syncobjs destroyed OK per decloop-40 run | 683 | 683 (no new leak) |

## The fix (libdrm-syncobj-stale-drmfd.patch, 1 file, +27 -3 lines)
Each table entry records which DRM open its `drm_fd` named when it was made (`drm_file_id()`: per-open devfs rdev for
real opens - XeGfx assigns instance minors round-robin; the XGDR minor for App Sandbox virtual fds). `drop()` destroys
the syncobj only if `drm_fd` still names that same open. Otherwise the file it belonged to was closed (the kernel freed
the syncobj with it) and nothing is sent. Lock order: `drop()` runs under xg_lock and may take xg_vfd_lock (via
drmXeGfxVirtualMinor); no path takes them in the opposite order. Exports/imports unchanged (`nm -gU`, `nm -u` identical).
Speculative/not covered: if an app keeps the original DRM file open under a different fd number (dup) and closes the
number the entry has, the syncobj stays until that file closes (bounded leak, freed at close). Which ANV/XeMTL call
makes the sync-file exports was not traced (not needed: the bug is in libdrm's bookkeeping, whoever exports).

## Build (reproducible)
Source: copy of ~/hackintosh/src/libdrm-build/drm (libdrm b97cbde1 + NvGfx/ArrowWhatever/Fromnowon 0014 + camfix) in
~/hackintosh/src/syncobj-fix/drm-base (unmodified) and drm-fix (patched). `bash build.sh <tree> <builddir>` (meson
release, SDKROOT=MacOSX15.4.sdk, then install_name_tool -id @loader_path/libdrm.2.dylib + codesign -s - -i libdrm.2).
- Gate: drm-base -> raw b2a537c3, shipped **536e644b = installed, byte-identical**.
- drm-fix built twice (build, build2): raw b7c74e3d, shipped **8cf9deaecc3b44b1157f24e1bf6c97725607ecc2a8e8b4f009db59c8fb17c38c** both times.

## Install (user; one change this boot)
    bash ~/hackintosh/usb/syncobj-fix-20261215/test/run-test.sh staged     # optional pre-check, no install: PASS
    sudo bash ~/hackintosh/usb/syncobj-fix-20261215/install-syncobj-fix.sh install
    reboot          (WindowServer and every GPU app load libdrm at start)
Note: `install-video-integrated.sh files` checks for libdrm 536e644b and would refuse while 8cf9deae is installed (its
`status` shows libdrm "(OTHER)"). Only matters if that installer's `files` step is re-run: restore first, or update its
SHA_DRM. The encode ANV links only libdrm's unchanged exports.

## Verify after reboot
    bash ~/hackintosh/usb/syncobj-fix-20261215/install-syncobj-fix.sh status        # 8cf9deae (syncobj-fix)
    /usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "idr_remove"'  # expect none (was 8 every boot)
    bash ~/hackintosh/usb/syncobj-fix-20261215/test/run-test.sh installed           # PASS, EINVAL 0
    ~/hackintosh/usb/video-integrated-20261215/build/vtcheck2-default -metal         # HW=YES as before
Also: RustDesk session, webcam (Photo Booth = sandbox XGDR virtual-fd path), Safari video.

## Rollback
    sudo bash ~/hackintosh/usb/syncobj-fix-20261215/install-syncobj-fix.sh restore && reboot
(backup /var/db/hp-xegfx-syncobjfix/libdrm.2.dylib.536e644b). Keep core-idrfix installed either way.

## Files
lib/libdrm.2.dylib (8cf9deae) | libdrm-syncobj-stale-drmfd.patch | build.sh | install-syncobj-fix.sh |
test/: run-test.sh, stalefd(.c), decloop(.m), destroycount(.c/.dylib: DYLD_INSERT counter of SYNCOBJ_DESTROY results),
hevc-1080.mov (copy of src/video-prores-mp4v/clips).

## Part 2: shutdown stall at the 14:25:01 reboot (explained, benign, no fix staged)
`spindump -i shutdown_stall_2026-12-15-142501_*.shutdownStall` (readable without sudo). Sampled 14:24:56.7-57.7
(2 s after the stall began). launchd's shutdown thread was only waiting; the one process still exiting was
**WindowServer [204], a zombie**, running on CPU (0.55 s CPU in 0.56 s) in its DRM file close, until 14:24:57.299:
`xg_fd_d_close -> linux_file_close -> drm_release_noglobal -> drm_file_free -> __i915_gem_free_objects ->
__i915_gem_object_put_pages -> i915_gem_object_put_pages_shmem -> xg_vm_object_destroy -> xg_vm_run_destroy ->
xg_vm_x_release -> XNU VM (IOMemoryMap/IOBufferMemoryDescriptor release)` (XeGfx 6cbf4b1a symbols; kernel frames
unsymbolicatable, no KDK). That is XeGfx freeing all of WindowServer's GPU buffers (HiDPI framebuffers etc.)
synchronously at exit: slow, but it finishes. Nothing else was involved: IO80211/ForbiddenItlwm, hpfnkeysd,
VTDecoderXPCService and the other daemons had already exited (only idle AppleSpell, AuthenticationServicesAgent,
duetexpertd, two DriverKit drivers remained). The reboot completed at 14:25:01 (~6 s after logout began 14:24:55).
Earlier reports look the same (10:28: 13 zombie GPU clients, XeGfx frames on the stacks, older core not symbolicated; 03:49
the same XeGfx offsets). It costs ~2-3 s per shutdown and only writes a report. A real fix would be in XeGfx (free BO pages
in a background worker, or skip page-by-page frees at system shutdown); that is a kernel change with real risk for a
few seconds' gain, so none is staged.
