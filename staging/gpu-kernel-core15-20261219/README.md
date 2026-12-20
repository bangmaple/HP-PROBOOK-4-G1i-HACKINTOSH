# gpu-kernel-core15-20261219: per-frame commit wait (issue 1) and first-bind page cost (issue 2)

Status (2026-12-19): staged only, nothing installed.
- XeGfx **core15 ac64dc48** = core14 e0bd6aaf + patch 61. Reproducible: core14 rebuilt bit-for-bit first, then two
  identical builds. Each change has its own runtime sysctl.
- **XeMTLDriver 4acde32e** = installed 601ea68b + a binary patch ("scheduled" only after submit). Tested in fresh
  processes, not installed.
- The boot script change that drops `/private/tmp/xemtl-sync-app-surf` is staged in `install-userland-sync.sh`.

| # | Finding | Proven / expected | Fix (switch) |
|---|---|---|---|
| 1a | The kernel already orders a consumer's GPU read after a producer's GPU write of the same IOSurface, across processes (xg_surf_sync, a fence per IOSurface, checked when requests are submitted) | PROVEN: consumer request wait time grows with the producer's GPU job (126 / 1456 / 5403 us) | - |
| 1b | With the flag hidden, 0.07 % of consumer reads are stale. Every stale read came from XeMTL reporting `scheduled` before the producer's execbuffer had even begun | PROVEN: 14 stale / 20000 iterations; per-iteration ioctl spy: each stale iteration = "scheduled, execbuffer not begun" | XeMTL 4acde32e: 0 stale / 16000 (flag hidden), commit stays 0.05-0.16 ms |
| 1c | core14 fenced at most 64 IOSurfaces per execbuffer, but ANV puts every memory object into every execbuffer (avg 110, max 2044 BOs) | PROVEN from source + BO counts; how many IOSurfaces a WindowServer composite really carries: core15 counter | core15 `debug.xegfx_surf_sync` 2 (1 = core14, 0 = off) |
| 1d | The flag costs the producer 0.6-3.5 ms per commit (CPU and GPU run one after the other) | PROVEN: hostrace, surfbench 1.4-1.9x fps without it when CPU and GPU work overlap | drop the flag (needs 1b + 1c) |
| 2a | `cond_resched()` = `thread_block(NULL)` for every 4 KB page in i915's shmem get_pages loop | PROVEN from source; cost ~0.2 us/page idle (user-space yield 0.27 us), more under load | core15 `debug.xegfx_cond_resched` 0 (1 = core14) |
| 2b | The rest of the ~1.9 us/page: XNU page allocation inside the contiguous IOBufferMemoryDescriptor, the shim's 64 KB memset (0.28 us/page), grab/insert | EXPECTED (proxies: XNU fault + zero 1.2 us/page in user space). Exact split: core15 `debug.xegfx_shmem_t` | counters, plus `debug.xegfx_shmem_zcheck` diagnostic (does IOKit zero already?) |

## Issue 1: per-frame commit sync wait

### How consumers synchronise with producer GPU writes on this stack (proven)
- Single-plane IOSurface textures are imported "by ticket": the plugin asks XeGfxAccel for the surface's
  IOMemoryDescriptor (`xgSurfTicket`), then announces it (`SURF_EXPECT`). The next `GEM_USERPTR` on that file becomes
  an `xg_iosurface` GEM object made of the surface's pages (xkpi `xg_i915_map.c`). Live counters: `surface imports
  52361 ... failed 0`. Every process gets its own GEM object, so i915's own dma-resv implicit sync cannot connect them.
- Cross-process ordering is XeGfx's own `xg_surf_sync`. Each IOSurface (keyed by its descriptor) has 8 fence slots,
  one per GPU context. In `eb_move_to_gpu` every execbuffer collects the unsignaled fences that other contexts left
  on its IOSurfaces. Its request's submit gate waits for them (`i915_sw_fence_await_dma_fence`, 200 ms cap), and then
  it publishes its own fence on those IOSurfaces. Reads and writes are treated the same (write-after-read is ordered
  too). This is IOSurface implicit fencing done in the kernel. It was already in core13/core14, so the boot script's
  comment "kernel lacks implicit fences 0021/0022" is out of date.
- WindowServer composites through the GPU (`iop_src_surf` 0: no app surface goes straight to a plane). The flip waits
  for WindowServer's own composite (XeGfxAccel surface marks), and the composite waits in the kernel for the app's
  fence. So the chain to the screen is fenced.
- XeMTL side (601ea68b disassembly, `nvmtlSubmitWithEvents` 0x77f93): for a non-WindowServer buffer that writes an
  IOSurface, `flushOn` (default on) submits it at commit, inline (`nvmtl_gsub_ahead_pass_ex`). `syncOn` (env
  `XEMTL_SYNC_APP_SURFACE=1` or the flag file, checked every second) then also waits for completion (the 0x783ad loop
  that is 26 % of Chrome's GPU main thread). A buffer containing `encodeWaitForEvent` (part+0x2298 = the MTLEvent,
  set in `nvmtlRecordWait:value:`) is exempt from both. That is unchanged here.
- Who creates the flag: `/usr/local/bin/xegfx-hp-tune.sh` (LaunchDaemon `org.hp.xegfx-tune`, RunAtLoad), boot part:
  `for f in xemtl-ws-nowait xemtl-sync-app-surf; do : > /private/tmp/$f; ...`. The env var can force the sync on but
  cannot turn it off while the file exists. Test processes therefore hide the file with
  `sandbox-exec -f tools/nosync.sb` (denies that one path).

### Evidence (fresh processes; `measurements/`)
- `tools/hostrace ITERS SPIN EV`: the producer process GPU-writes a global IOSurface, commits, calls
  `waitUntilScheduled` (what Chrome does before handing a surface to CoreAnimation), then signals. The consumer
  process samples the surface with a new texture and then checks it on the CPU.
- Kernel gating works: `debug.xegfx_rq` "other" dep (queued -> ready) per run grows with the producer's job:
  spin 0/2048/8192 -> mean 126/1456/5403 us (`kernel-gating-dep-core14.txt`).
- Flag hidden, core14 + 601ea68b: **14 stale / 20000** (spin 64 and 256), 5 / 10000 at spin 0. Flag visible:
  **0 / 25000+** (`race-ab-core14.txt`, `hostrace-*`). Each stale read is a whole-frame-old value, and the CPU still
  sees the old value after the consumer finished. So the consumer ran entirely before the producer's write.
- Root cause pinned with `tools/ebspy.dylib` (DYLD_INSERT_LIBRARIES; counts the process's DRM_I915_GEM_EXECBUFFER2
  ioctls). 3 of 3 stale iterations in 8000 were iterations where `waitUntilScheduled` returned before the producer
  had begun any execbuffer ("early iter N (execbuffer not begun)", `race-ebspy-corr-core14.txt`). Early events
  without a stale read are cases where the consumer happened to come after anyway.
- Where XeMTL marks "scheduled": `-[XeMTLCommandBuffer nvmtlAdvancePart]` calls `nvmtlMarkScheduled` at 0x74187,
  then `nvmtl_vk_submit_wait_at` (= `submit_begin_at` with vkQueueSubmit, then `submit_finish` with
  vkWaitForFences) at 0x74317. `nvmtl_gsub_ahead_pass_ex` does the same: mark at 0xbf611 (selector in [rbp-0x2a0],
  loaded at 0xbeadb from selref 0x1486a8), `submit_begin_at` at 0xbf6a3. Metal's contract is that scheduled means
  handed to the GPU. A consumer that starts in that window is not covered by the kernel fence, because the
  producer's fence does not exist yet.
- The first patch version moved only the 0x74317 path: still 12 stale / 20000 (`race-xemtl-sched-patch.txt`). That
  ruled out that path alone and led to the gsub site.

### Fix
- `tools/patch_xemtl_sched_after_submit.py` (601ea68b -> 4acde32e, anchors checked, ad-hoc signed with the original
  identifier). The early marks at 0x74187 and 0xbf611 become NOPs. Two caves in __TEXT slack (0x132e00 and 0x132e40;
  601ea68b uses 0x132c00):
  - `submit_wait_at` copy: `begin_at`, then `[self nvmtlMarkScheduled]`, then `finish`.
  - ahead-pass wrapper: `begin_at`, then `[cb nvmtlMarkScheduled]`.
  - Empty parts and completion (`nvmtlFinishExecution`) still mark scheduled, and the call is idempotent. A path I
    missed would report scheduled at completion: slower, never early.
- Result with the flag hidden: **0 stale, 0 early / 16000** (spin 0 and 256). Same session, 601ea68b: 14 stale,
  47 early (`race-xemtl-sched-patch-v2.txt`). commit + waitUntilScheduled: 0.05/0.08/0.16 ms (spin 0/256/2048),
  the same as unpatched with the flag hidden. Flag on: 0.62/1.07/3.50 ms.
- Regression, patched driver: rtest (all 8 round-clip cases right), drawbench 4 modes 0 bad pixels, planebench PASS,
  gpubench stress PASS, combined nv12 values OK (`xemtl-4acde32e-regression.txt`).
- Kernel side (core15, patch 61): `xg_surf_sync_eb()` hands every IOSurface object of the execbuffer to the fence code.
  core14 kept the first 64 met. `xg_surf_sync_exec_eb()` sizes its sync/dep/drop arrays from that count: the old
  2 KB stack block when it fits, else one allocation before the lock. So no surface, dependency or replaced fence is
  dropped any more. In core14 a full `drops[]` made the code keep a context's OLDER fence as the dependency.
  Duplicate removal moved out of the irq-off spinlock. Evicting the oldest live slot stays safe, because the new
  fence was just made to wait for it. New counters: last line of `debug.xegfx_uhold` (`surf sync: mode,
  execbufs, max surfaces, large, left out, waits, signaled, ...`). `left out` is non-zero only in mode 1.
- Userland: `install-userland-sync.sh install` installs 4acde32e and edits the boot script so it no longer creates the
  flag (backups in `/var/db/hp-gpu-core15/`). It refuses unless core15 is loaded or installed.

### Throughput (Chrome-like loop, `tools/surfbench FRAMES SPIN CPU_US`, `measurements/surfbench.txt`)
| GPU work, CPU 3 ms/frame | flag on | flag off (4acde32e) |
|---|---|---|
| clear only | 219 fps, commit 1.55 ms | 321 fps, commit 0.10 ms |
| spin 2048 (~3.4 ms GPU) | 133 fps, commit 4.49 ms | 253 fps, commit 0.07 ms |
| spin 4096 | 99 fps, commit 7.04 ms | 144 fps, commit 0.09 ms |
| spin 2048, CPU only 1 ms (GPU-bound) | 220-228 fps | 206-213 fps (601ea68b the same: not from the patch) |
- In loops with comparable CPU and GPU work the frame takes max(CPU, GPU) instead of CPU + GPU: 1.4-1.9x fps.
- A purely GPU-bound loop measured 5-8 % slower without the per-frame wait. Cause not investigated (deeper queue /
  clock behaviour). Chrome's profile (26 % of its GPU main thread asleep in commit) is the overlapping case.

### Not proven / limits
- Chrome itself without the flag: not run (needs the driver installed: the GPU sandbox reads only /Library/GPUBundles).
- How many IOSurfaces a WindowServer composite carries (so whether the 64 cap ever bit): core15 counter `max ... surfaces`.
- CPU readers (IOSurfaceLock in another process) are not ordered by the kernel fence. Apps reading another app's
  surface on the CPU right after its GPU write could see old data without the flag. WindowServer composites on the GPU.
- Buffers with `encodeWaitForEvent` were exempt from flush and sync before and still are.
- Possible link to gpu-glitch-20261218 bug 1 (Chrome omnibox stale rectangle, seen WITH the flag): such exempt buffers
  got no commit wait, so 601ea68b's early `scheduled` could let Chrome hand a surface to WindowServer before its
  execbuffer existed. 4acde32e removes that window too. Plausible, not reproduced.

## Issue 2: first-bind cost per fresh shmem page (core14: ~1.9 us/page beyond the IOKit calls)
- Today (core14, `measurements/newbo-core14.txt`): a new private buffer per submit costs 24/32/64 MB =
  14.8/20.5/37.7 ms (64 MB = 16384 pages = 2.3 us/page). Shared 64 MB 1.9 ms, so i915's sg build + DMA map + PTE
  writes take at most ~0.12 us/page. Earlier fit (core13 vs core14): 5.4 us per IOKit run + 1.9 us per page.
- Per-page path from source: `shmem_sg_alloc_table` loop, for every page:
  - `cond_resched()` -> LinuxKPI `sched_relinquish()` -> shim **`thread_block(NULL)`**: a full scheduler pass, and a
    switch whenever another thread is runnable.
  - `shmem_read_folio_gfp` -> object write lock -> `vm_page_grab_valid` (radix lookup, busy, wire, unbusy).
  - On a miss (1 in 16 pages): `xg_vm_alloc_shmem`: IOKit contiguous run (`IOBufferMemoryDescriptor
    inTaskWithPhysicalMask`, XNU allocates, maps and probably zero-fills each page), page records, 64 KB memset,
    16 radix inserts.
  - Then `i915_gem_gtt_prepare_pages` and the bind.
- Proxies (user space, this machine): one `sched_yield` 0.27 us (thread_block about 0.15-0.2 us without a switch).
  XNU zero-fill fault + map 1.2 us/page. memset of 64 KB chunks 0.28 us/page. Sum is in line with ~1.9 us/page.
- Fix in core15 (root cause of the yield cost): `cond_resched()` no longer calls `thread_block`
  (`debug.xegfx_cond_resched` 0, default). Linux yields there only when the scheduler already asked for it. XNU
  preempts kernel threads by itself wherever preemption is on, and `cond_resched()` is only legal where sleeping is
  legal. `yield()`/`kern_yield()` (explicit waits) are unchanged. 1 = core14 behaviour.
- Counters (core15, read-only `debug.xegfx_shmem_t`): shmem `get_pages` objects/pages/time; grab pages/time; for runs
  IOKit time, setup time, zero time and insert time (each also per page); cond_resched yields and skips; zero-check
  results. Diagnostic `debug.xegfx_shmem_zcheck=1`: checks whether each new run is already all zero before the
  memset. 0 "not already zero" over thousands of runs = IOKit zero-fills, so the memset is a second zeroing. That is
  the next fix, NOT made blind: skipping a needed zero would leak other processes' memory to GPU clients.
- Expected (not measured: needs core15 loaded): 64 MB first bind 37.7 ms -> roughly 31-34 ms from the yield alone on
  an idle machine, more under load (each yield can give the CPU to another runnable thread). `debug.xegfx_shmem_t`
  then gives the exact split for the next step: double zero, or a page-run pool / bigger runs if IOKit dominates.
- No-reboot experiment already possible on core14 (sudo): `sysctl debug.xegfx_shmem_run=64` (256 KB runs) amortises
  the 5.4 us per run further (expected ~0.25 us/page). Halving fallback and the 20 ms back-off are already in core14.
  Default left at 16 (upstream's choice) until measured.

## Switches (all runtime, sudo, no reboot)
| sysctl | core15 default | old behaviour | meaning |
|---|---|---|---|
| `debug.xegfx_surf_sync` | 2 | 1 (core14), 0 = off | IOSurface fence on all / first 64 / no IOSurfaces of an execbuffer |
| `debug.xegfx_cond_resched` | 0 | 1 (core14) | voluntary `thread_block` in LinuxKPI `cond_resched()` |
| `debug.xegfx_shmem_zcheck` | 0 | - | diagnostic: was a new IOKit run already zero? |
| `debug.xegfx_shmem_run` | 16 | (core14 switch) | shmem pages per IOKit run |
| `debug.xegfx_shmem_t`, `debug.xegfx_build` | read-only | - | stage timing, build id |
- Userland quick off switch: `sudo touch /private/tmp/xemtl-sync-app-surf && sudo chmod 644 /private/tmp/xemtl-sync-app-surf`
  (apps re-check it every second).

## Build and reproducibility (no sudo)
- `bash build-core15.sh`:
  - copies `~/hackintosh/src/sleep-blank/tree13`, applies gemini-gpu patch 60, full-builds;
  - gate: **e0bd6aaf** = installed core14, PASSED;
  - applies `patches/61-xegfx-core15.patch`, builds twice: **ac64dc482cf13e0a5082822c889fcc7b331198651817e1d4ed92211594024283**
    both times, equal to the dev-tree build in another directory.
- Undefined symbols identical to core14 (no new imports). Link/kpi/shadow checks ok. No rendezvous/xcall imports;
  the patch adds no cross-CPU calls. CFBundleVersion 0.0.44 -> 0.0.45. `debug.xegfx_build` = "core15 ...".
  kmutil diagnostics: only ownership and ad-hoc signature notes, the same as core14.
- XeMTL: `python3 -I tools/patch_xemtl_sched_after_submit.py IN OUT && codesign -f -s - -i
  XeMTLDriver-55554944e2ac9fe07aeb31e5a797b2fc58c60273 OUT` from 601ea68b gives
  **4acde32ea7470eda1251295f61c9820ae35f12e4615007001eb04414afedefb3** (deterministic, checked twice).
- Hashes: `SHA256SUMS`. Source tree: `~/hackintosh/src/gpu-core15/tree15` (dev), `tree15-build` (from recipe).

## Install (user; one reboot for both parts)
```
U=~/hackintosh/usb/gpu-kernel-core15-20261219
bash $U/install-userland-sync.sh pretest      # no sudo: staged XeMTL, flag hidden: race 0/0, rtest, drawbench -> PRETEST PASSED
sudo bash $U/install-core15.sh install        # core14 -> core15 (saved to /var/db/hp-gpu-core15/), Aux KC rebuilt
sudo bash $U/install-userland-sync.sh install # XeMTL 601ea68b -> 4acde32e; boot script stops creating the flag
# reboot
```
- More conservative (one change per boot): reboot after `install-core15.sh install`, run `verify.sh`, then do the
  userland install and reboot again. The userland step refuses without core15.

## Verify after the reboot (no sudo): `bash verify.sh`
- status: core15 ac64dc48 loaded, `surf_sync = 2`, `cond_resched = 0`. XeMTL 4acde32e, flag absent, boot script
  does not create it.
- newbo: lower than 14.8/20.5/37.7 ms (expected about -10-20 %), and `debug.xegfx_shmem_t` shows the split.
- race: 0 stale / 0 early_scheduled over 8000.
- `surf sync:` line: execbufs growing, `left out 0`, `max ... surfaces` = the real IOSurface count per composite.
- surfbench: flag hidden is about the same as "as installed" (both without the flag now). Before: on 133-219 fps vs off 253-321.
- Then real Chrome: WebGL Aquarium 30000 fish (was 30-32 fps with the perf ANV); `sample <GPU pid>` should no longer
  show ~26 % in `pthread_cond_wait` under `-[XeMTLCommandBuffer commit]`. Watch for stale or half-drawn regions.
- Optional sudo A/B lines are printed at the end of verify.sh (cond_resched 1 vs 0, zcheck, surf_sync 0 = both
  protections off, where stale reads are expected).

## Rollback
- Quick, runtime: `sudo sysctl debug.xegfx_surf_sync=1` / `debug.xegfx_cond_resched=1` (core14 behaviour). Flag
  back: `sudo touch /private/tmp/xemtl-sync-app-surf && sudo chmod 644 /private/tmp/xemtl-sync-app-surf`.
- Userland: `sudo bash $U/install-userland-sync.sh rollback`. It recreates the flag first, then restores 601ea68b
  and the boot script. Apps pick up the old driver at relaunch, WindowServer at reboot.
- Kernel: `sudo bash $U/install-core15.sh rollback`, then reboot (core14 from /var/db/hp-gpu-core15 or
  gemini-gpu-20261219/core14).
- Desktop does not come up: boot the OpenCore HP entry `OCSAFE` (XeGfx dormant) or Safe Mode, run
  `install-core15.sh rollback` (and the userland rollback), reboot.

## Risks
- Kernel: the fence now may allocate (exact size, before the lock, `I915_FENCE_GFP`) for execbuffers with more than 14
  IOSurfaces; on failure the execbuffer returns -ENOMEM (i915 convention). With hundreds of IOSurfaces a composite
  also waits on more fences than before, which is the point but could add latency if apps keep the GPU busy.
  `cond_resched` 0: a loop that only progresses because it yields would spin until preempted (none found in the
  i915 paths; switch back with 1).
- XeMTL: a binary patch of ObjC control flow (3 sites, 2 caves). WindowServer's scheduled callbacks now come after
  its submit ioctl (~1 ms avg) instead of just before. Tested only with the bench tools, not in daily use.
- Tested on hardware only in user space. The kernel change is checked by build, link and symbol checks only.

## Files
- `core15/XeGfx.kext`, `patches/61-xegfx-core15.patch`, `build-core15.sh`, `install-core15.sh`, `verify.sh`.
- `xemtl/XeMTLDriver` (4acde32e), `install-userland-sync.sh`, `tools/patch_xemtl_sched_after_submit.py`.
- `tools/`:
  - race tests: `hostrace(.m)` (with producer commit timing and ebspy hook), `ebspy.c/.dylib`, `nosync.sb`, `race-ab.sh`;
  - benches: `surfbench(.m)`, `newbo(.m)`;
  - copies: `rtest`, `drawbench`, `gem2.mjs`, `fullbuild.sh`, `xemtl_load.h`.
- `measurements/`: every run quoted above. Dev sources: `~/hackintosh/src/gpu-core15/`.
