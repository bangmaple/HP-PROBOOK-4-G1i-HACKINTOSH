# gemini-gpu-20261219: gemini.google.com/app animations freeze/lag and the GPU clock drops

Status (2026-12-19 ~02:50): root cause PROVEN (kernel shim page allocator). Fix STAGED: XeGfx core14 e0bd6aaf =
installed core13 48f31909 + patch 60. Built reproducibly; NOT tested on hardware (kernel change: needs install + reboot).
Nothing installed.

## Symptom (user)
- On gemini.google.com/app the page animations (load gradient/sparkle, prompt box) lag or freeze; the GPU clock
  readout drops (100-650 MHz). YouTube plays normally.

## Reproduction (no login needed)
- `~/hackintosh/tools/pw-gpu/gem2.mjs [secs] [chromium args]`: Playwright Chromium 161 (Chrome for Testing, headed,
  fresh profile), opens gemini.google.com/app, counts requestAnimationFrame callbacks per second.
  Run: `PATH=~/tools/node-v26.15.0-darwin-x64/bin:$PATH PLAYWRIGHT_BROWSERS_PATH=~/hackintosh/tools/pw-gpu/browsers node gem2.mjs 25`
- `tools/telem.sh SECS OUT`: GT act/req and RC6 % per 250 ms (read-only sysctls).
- Result, 8 runs, every run (not only the first): after the first ~0.5 s the page gets **0 frames for 10-25 s**
  (single rAF gaps of 8-14 s), then a steady 60 fps (median 16.7 ms, p95 17.7 ms). During the freeze:
  - Chromium GPU process: ~100 % CPU (`ps`), renderer ~0 %, WindowServer 2-10 %.
  - GT: act 1400-1850 MHz with short dips to 250-600 MHz, **RC6 ~90-100 %** = the GPU is idle. The clock drop the user
    sees is SLPC lowering an idle GT, not a clamp (no live GT limit reason).
- Same page with `--disable-features=SkiaGraphite` (Chrome's Ganesh backend): **no freeze**, 36-60 fps from second 2.
  So the trigger is Chrome's Skia Graphite (Dawn/Metal) path, which Chrome now uses by default.

## Where the time goes (proven)
1. `sample` of the Chromium GPU process during the freeze (warm shader caches, 2401 samples, 6 s): main thread
   2096/2401 (87 %) in `-[XeMTLCommandBuffer commit] -> nvmtlSubmitWithEvents -> nvmtl_gsub_ahead_pass_ex ->
   vkQueueSubmit -> anv_queue_submit -> anv_gem_execbuffer_impl -> drmIoctl -> __ioctl`; another 150 in
   `i915_gem_create` (new depth texture). Nothing else in user space is busy, so the 100 % CPU is kernel time inside
   the execbuffer ioctl.
   (An earlier, cold-profile sample also showed Graphite pipeline compiles on worker threads - ANV `brw_compile_*`,
   Mesa disk cache not active in Chrome - but a run with a warm `MESA_SHADER_CACHE_DIR` still froze the same way,
   so compiles are not the cause. Side finding below.)
2. Kernel per-stage execbuffer timing `sysctl -n debug.xegfx_eb`, delta over 6 s of the freeze:
   ```
   ioctl     n 68  avg 61 803 us
   validate  n 68  avg 60 901 us
   v:pin     n 68  avg 60 845 us   <- 98.5 % of the ioctl
   lut_miss  69 (one brand-new GEM handle per execbuf), ~216 buffers per execbuf
   ```
   Same counters under Ganesh: ioctl 654 us, v:pin 30 us. So each Graphite submit spends ~60 ms in
   `eb_validate_vmas -> eb_pin_vma -> i915_vma_pin_ww` binding a NEW object for the first time.
3. What the new objects are (XEMTL_VERBOSE log of the GPU process, 12 s): Graphite creates 4x MSAA colour + 4x
   Depth32F attachments (sizes like 3072x512, 2560x416, 1536x256, ...): **62 attachments, 2170 MB, 43 of them > 16 MB**.
4. Isolated in a fresh process (`~/hackintosh/src/gemini-gpu/newbo.m`, installed driver): a submit that first uses a
   brand-new private MTLBuffer costs
   ```
   16 MB  4 ms   (XeMTL sub-allocates <= 16 MB from its pools)
   24 MB 45 ms
   32 MB 70 ms
   64 MB 118-122 ms   (~7 us per 4 KB page; Linux i915 needs ~0.2 us/page)
   ```
   and `debug.xegfx_eb` puts that time in `v:pin` again. Shared (host) buffers of 64 MB: 2.3 ms. Live object
   count alone (2000 objects, `bocount.m`) costs only ~1 ms per submit - not the problem.

## Root cause (proven by measurement + source)
- First bind of a shmem GEM object = `i915_gem_object_get_pages` -> shmem page read -> shim
  `vm_page_grab_valid()` -> `xg_vm_alloc_obj()` -> `vm_page_alloc_noobj_contig_domain(npages = 1)` ->
  `xg_vm_run_alloc()` -> `xg_vm_x_alloc()` = **one `IOBufferMemoryDescriptor::inTaskWithPhysicalMask(
  kIOMemoryPhysicallyContiguous)` per 4 KB page**, plus two mallocs, two pctrie inserts under `xg_vm_mtx` and a
  page zero. (`NvGfx-combined/gpu/xegfx/shim/src/fbsd/xg_vm.c` 1092, 747, `shim/src/xnu/xg_vm.cpp` 60.)
  64 MB = 16 384 IOKit allocations = ~120 ms of kernel CPU in the submitting thread.
- Graphite allocates fresh MSAA/depth scratch targets as Gemini's animated elements change size, so nearly every
  submit carries one fresh 20-50 MB object -> 60 ms+ per submit -> 0-10 fps, GPU idle (RC6 ~100 %) -> SLPC drops the
  clock. Ganesh draws the same page without big MSAA targets, YouTube (video planes, host-imported IOSurfaces)
  allocates no big private objects, so both are smooth.
- Upstream already hit this: ThinkBook patches `0028-xegfx-shmem-contiguous-multipage-runs` and
  `0035-xegfx-shmem-contig-adaptive-backoff` allocate shmem pages in multi-page runs, on top of a base change
  "S37.31 P1: batched shmem pool allocation" (`xg_vm_shmem_batch`, sysctls `debug.xegfx_shmem_batch`,
  `debug.xegfx_vmap_fast`). None of these is in our trees (`NvGfx*`, grep count 0) or in the installed core
  (the sysctls do not exist).

## Side finding (not the cause, worth a separate fix)
- Non-sandboxed processes print `Failed to create /var/folders/zz/zyxvpxvq6csfxvn_n0000000000000/C/loginwindow for
  shader cache (Permission denied)---disabling.` The driver points Mesa's disk cache at a path from another
  user/process (loginwindow, root's folder), so ANV recompiles every shader backend in every process start. Chrome's
  GPU process does not map any Mesa cache either. Costs pipeline-creation time at every app start, not the freeze.

## Fix (staged): core14 e0bd6aaf = core13 48f31909 + patch 60
- `patches/60-xegfx-core-shmem-runs.patch` (shim `xg_vm.c` + one sysctl in `xg_kext.cpp`): on a page miss in a swap
  (shmem) object, `vm_page_grab_valid()` now calls `xg_vm_alloc_shmem()`, which allocates the empty range that follows
  the page (at most `debug.xegfx_shmem_run` = 16 pages = 64 KB, never past the object's end) as ONE contiguous run,
  zeroes it once, inserts all its pages valid and unbusied (the state put_pages leaves pages in) and returns the first
  page busied as before. The next grabs of that object find their pages. 16x fewer IOKit allocations.
  - Same idea as upstream ThinkBook 0028/0035 (their default also settled at 16 pages with a back-off), written for our
    tree, which lacks their batched-grab base (S37.31 P1).
  - Contiguous scans can be slow on fragmented RAM: a failed run halves (16, 8, 4, 2), and a failed or > 20 ms run
    allocation turns runs off for 60 s (old single-page path). Counters: `sysctl debug.xegfx_uhold` last line
    `shmem runs: max, runs, pages, fallbacks, backoffs`.
  - Runtime switch, no reinstall: `sudo sysctl debug.xegfx_shmem_run=0` = old behaviour for new allocations.
  - Unchanged: userptr/IOSurface imports, non-default memattr (WC/UC) objects, every other allocation.
- Why this is the root cause and not the bind: a 64 MB SHARED buffer (userptr: pages already exist, same 16 384 PTE
  writes and the same eb_pin_vma path) costs 2.3 ms; the 64 MB PRIVATE one costs 118 ms. The difference is page
  allocation, i.e. `xg_vm_x_alloc()` per page.
- Expected (not measured, needs the kernel loaded): 64 MB first bind ~120 ms -> roughly 10-15 ms; Graphite submits on
  Gemini from ~60 ms to a few ms; no 10-25 s freeze; GT stays busy so SLPC keeps the clock up.
- Build (reproducible, no sudo): `bash build-core14.sh` copies `~/hackintosh/src/sleep-blank/tree13`, full-builds it
  (the old trees' objects were purged, so all 425 sources; ~30 s) and checks it gives the installed **48f31909**
  bit-for-bit (gate passed), applies patch 60, builds twice: **e0bd6aaf** both times
  (`e0bd6aaf16c76d75c8eff21cabb6a6dd25d1c19ebb95889efc00e98dbc7cf8b2`). Undefined symbols identical to core13;
  link/kpi/shadow checks ok; Info.plist and firmware resources identical. Source tree: `~/hackintosh/src/gemini-gpu/tree14`.
- Hashes: see `SHA256SUMS`.

## Install (user; one change this boot)
```
U=~/hackintosh/usb/gemini-gpu-20261219
sudo bash $U/install-core14.sh install   # checks staged sha e0bd6aaf and installed core13 48f31909, saves core13 to
                                         # /var/db/hp-gemini-gpu/, copies to /Library/Extensions, rebuilds the Aux KC
                                         # (BootKernelExtensions.kc untouched)
# then reboot
```
## Verify after the reboot (no sudo)
```
bash $U/verify.sh
```
- `status`: installed core e0bd6aaf, `debug.xegfx_shmem_run = 16`.
- newbo: 24/32/64 MB new private buffers should drop from 45/70/120 ms to a few ms.
- Gemini: frames per second should be ~60 within 1-2 s of load (core13: 0 for 10-25 s); execbuffer `v:pin` avg in the
  hundreds of us, not ~61 000.
- `shmem runs:` counters grow; `backoffs` should stay 0 or small.
- Then in real Chrome: open gemini.google.com/app, watch the GPU clock and animation.

## Rollback
- Quick (no reboot): `sudo sysctl debug.xegfx_shmem_run=0` (new objects use the old per-page path).
- Full: `sudo bash $U/install-core14.sh rollback` then reboot (puts the saved core13 back, rebuilds the Aux KC).
  Also staged: `~/hackintosh/usb/sleep-blank-20261217/core13` (`install-core13.sh`).
- If the desktop does not come up: boot the `OpenCore`/`OCSAFE` entry (XeGfx dormant), run the rollback, reboot.

## Risks
- Kernel change in the GEM page path; tested only by build/link checks, not on hardware.
- Pages of a run are returned to IOKit only when all 16 are freed (whole-object frees are the normal case, so little
  extra memory is held). Partially populated objects allocate up to 15 pages early (they are the object's own pages).
- XNU contiguous allocation runs under the object lock, as the single-page allocation already did.

## Not done / next
- Mesa disk cache side finding (above): separate driver fix.
- Chrome-side mitigation for the user while core14 is untested: `--disable-features=SkiaGraphite` (Ganesh) removes the
  freeze in the Playwright repro (36-60 fps from second 2). Declared workaround only.
- Files: `tools/` (gem2.mjs, telem.sh, newbo.m/bocount.m + binaries, fullbuild.sh), `patches/`, `core14/`,
  `build-core14.sh`, `install-core14.sh`, `verify.sh`, `SHA256SUMS`.
