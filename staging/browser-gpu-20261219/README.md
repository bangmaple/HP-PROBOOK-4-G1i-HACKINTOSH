# browser-gpu-20261219: GPU-bound stalls in Chrome (MotionMark outliers, Gemini send stall)

Status (2026-12-19 ~04:15): one root cause PROVEN and fixed in ANV source (staged, reproducible, tested in Playwright
Chromium without installing); a second, kernel-side cause measured but NOT fixed (diag plan below). MotionMark outliers:
NOT a GPU-side defect (CPU-bound, noise). Nothing installed.

## Summary
| # | Finding | Evidence | Status |
|---|---|---|---|
| 1 | Graphite (through XeMTL) creates and frees 4x MSAA colour+depth pairs of 34-245 MB at animation rate on Gemini; ANV gives every one a brand-new GEM object (no reuse) -> page alloc + zeroing + first bind in execbuffer, GPU idle | ANV BO log: each size allocated/freed 4x in 14 s; pin time = 0.8 ms per fresh MB across 4 runs | **FIXED** (ANV big-BO reuse, d02067c2) |
| 2 | XeGfx first bind still ~2-3 us per fresh 4 KB page after core14 (userptr: 0.275 us/page) | newbo 64 MB 37 ms vs shared 1.9 ms; fit 5.4 us/IOKit run + 1.9 us/page | measured, NOT fixed (needs kernel timing build) |
| 3 | MotionMark Leaves/Images/Design/Suits outliers | Playwright: Suits 1465-1617, Design 126-150, Leaves 485-2870; GT 40-76 % idle while GPU process CPU-bound | no GPU defect; user's scores = CPU contention + ramp-controller noise |
| 4 | Gemini "1.5 s frames while GT 90-95 % busy" after send | not reproduced logged out at DPR 2 (send: 60 fps, one run 38-41 fps) | open (see Not done) |


Base state: XeGfx core14 e0bd6aaf installed (`debug.xegfx_shmem_run` 16), XeMTLDriver 601ea68b.

## Tools
- `tools/run.sh TAG URL SECS [chromium args]`: Playwright Chromium 161 (`~/hackintosh/tools/pw-gpu`, headed, window
  1600x1000 pt at DPR 2), logs rAF frames/s (`tools/mm.mjs`, symlink), GT act/req + RC6 % per 250 ms (`tools/telem.sh`),
  GPU-process CPU %, `debug.xegfx_eb` per-stage delta. Env: `SAMPLE_AT=<s>` (sample GPU process 5 s),
  `RESULT=1` (print page text at end), `SANDBOX=1` (Chromium sandbox on), `EVAL_AT/EVAL_JS`, `SHOT=<png>`.
- MotionMark developer URL (single test, starts at once):
  `https://browserbench.org/MotionMark1.3.1/developer.html?suite-name=MotionMark&test-name=Suits&controller=ramp|fixed&complexity=N&test-interval=30&display=minimal&tiles=big&frame-rate=60&system-frame-rate=60&time-measurement=performance&warmup-length=2000&warmup-frame-count=30&first-frame-minimum-length=0`
- Outputs: `measurements/TAG.{fps,gt,cpu,eb}.txt`.

## Step 1: MotionMark in Playwright Chromium (Graphite, default flags)
- Fixed complexity, Suits 20 / 200 / 1000: 60 fps steady after a 1-2 s start hitch; renders correctly (screenshot).
- Ramp, single test: Suits **1617** (sandbox on: 1561), Design **150**.
- Full suite (index page, all 8): total **2187** @60fps ±52 %: Multiply 439 (±685 %), Canvas Arcs 6327, Leaves 2870,
  Paths 18716, Canvas Lines 26034, Images 729, Design 126, Suits 1465.
- User's Chrome 159 (same machine, same core14): total 728, Leaves 197, Images 673, Design 36, Suits 4.
  => With default flags the GPU stack does NOT reproduce the outliers. The difference is in the user's Chrome setup.
- Same full suite with the user's chrome://flags (`--enable-zero-copy --enable-gpu-rasterization --ignore-gpu-blocklist`):
  total 2200 ±17 %: Multiply 4606, Canvas Arcs 10372, Leaves **485 (±73 %)**, Paths 11172, Canvas Lines 30373,
  Images **394**, Design 127, Suits 1401. Run-to-run noise is large (Multiply 439 vs 4606), and another agent was
  building Mesa (~10 clang jobs) during these runs.
- Leaves fixed 1500, default vs zero-copy, two rounds: round 1 (build running) 40-51 fps with **RC6 69-76 %** (GPU
  mostly idle) and GPU-process CPU 65-67 %; round 2 (quiet) 55-62 fps, RC6 40-46 %. => Leaves is CPU-bound in Chrome
  (renderer/GPU-process), not GPU-bound. The user's Leaves 197 / Suits 4 / Design 36 are most likely CPU contention
  during the run (agents building at 03:1x-03:2x) plus the ramp controller's sensitivity to hitches; no GPU-side
  defect found for MotionMark.
- Per-submit kernel cost during MotionMark: execbuffer ioctl 0.4-0.9 ms avg, `v:pin` 0.1-0.46 ms avg (270-330 submits/s).

## Step 2: Gemini (logged out works: prompt sent, answer rendered)
- `TYPE_AT=8 TYPE_TEXT=... bash tools/run.sh gem-send2-graphite https://gemini.google.com/app 20` (core14 installed).
- Page load: **1-1.7 s frames for ~6 s** (0-2 rAF/s), GPU idle (RC6 72-93 %). Per second (`tools/ebsec.sh`):
  ~40 execbuffers/s, `v:pin` avg **18-27 ms** per execbuffer (~1 s of pinning per second = the GPU process main thread
  is all execbuffer), ~1.2 brand-new GEM handles per execbuffer.
- After send: mostly 60 fps, one second at 38-41 fps with 100-150 ms frames in one run, smooth in another.
  The user's GPU-bound 1.5 s frames were NOT reproduced at DPR 2 in Chromium 161 logged out; what does reproduce is the
  same kind of first-bind stall at load (kernel time, GPU idle).
- `newbo` on core14: first submit of a new private buffer 24/32/64 MB = 16/22/37 ms (core13: 45/70/120); shared
  64 MB = 1.9 ms. Fit over core13/core14: ~5.4 us per IOKit run allocation + **~1.9 us per page** still in the
  shmem path (userptr imports cost 0.275 us/page). core14 cut the IOKit-call part; the per-page part remains.
- `XEMTL_MEM_TIER=full` (arena 128 MiB blocks, images up to 32 MiB) did NOT help: still 26-49 new handles/s with
  14-58 ms pins. So most new GEM objects during the stall are not arena-eligible textures. Texture log (verbose):
  128 textures in 12 s; repeated sizes such as 4096x512 4x Depth32F (32 MB) created 5 times.
- Next: identify the new GEM objects (ANV BO log, `ANV_BOLOG`, our ANV build via `XEMTL_ICD_LIB`).

## Step 3: root cause 1 (PROVEN): big render targets never reused
- `ANV_BOLOG` diag build (our ANV via `XEMTL_ICD_LIB`, Playwright Chromium, Gemini load, 14 s): GEM objects `user`
  (flags 0x100a08 = AUX_CCS | NO_LOCAL_MEM | AUX_TT_ALIGNED | HOST_COHERENT) of 34.3/40.8, 51.4/61.2, 68.5/81.6,
  77.1/91.8, 102.8/122.4, 137.0/163.1, 205.6/244.7 MB = Graphite's 4x MSAA colour + depth targets (approx-fit sizes)
  for the growing glow animation, each freed ~150-370 ms later and the SAME sizes allocated again (each 4x in 14 s).
  Texture log matches (newTextureWithDescriptor type 2 = 2DMultisample, e.g. 4096x512 Depth32F 5x).
- XeMTL sub-allocates only images <= 4 MiB (compact tier) and parks only MTLBuffers; ANV has no BO cache (unlike
  iris' bucket cache). So every target = fresh GEM object = shmem page allocation + zero + first bind inside the
  next execbuffer (`v:pin`), on the GPU process main thread, GPU idle.
- Proportionality (4 runs): fresh MB 4872/4797/3473/3473 -> pin ms 4015/3789/2877/3099 = **~0.82 ms per fresh MB**.
- `XEMTL_MEM_TIER=full` does not help (these targets are > 32 MiB).

## Fix: `patches/anv-big-bo-reuse.patch` (ANV, 3 files)
- `anv_device_release_bo`: the last release of a plain process-private BO >= 8 MB parks it (GEM handle, pages, GPU
  address and binding kept) instead of closing it. `anv_device_alloc_bo`: an allocation of exactly the same size and
  flags (address aligned as required, no explicit address) takes a parked BO. Parked BOs expire after 1.5 s; at most
  32 BOs / 2 GiB, oldest evicted first; all are closed at device destroy and before retrying a failed gem_create.
- Eligible flags only: HOST_COHERENT/CACHED, NO_LOCAL_MEM, LOCAL_MEM_CPU_VISIBLE, AUX_TT_ALIGNED, AUX_CCS,
  COMPRESSED, 32BIT_ADDRESS. Never: external/imported/host-ptr/scanout/protected/fixed or client address/
  descriptor pools/TR-TT/internal mapped/slab/implicit sync.
- Contents are not cleared: Vulkan memory is undefined at allocation, the BO stays in its process, XeMTL's own buffer
  park already reuses memory the same way. AUX-TT mappings belong to images (added at bind, removed at image destroy),
  so a reused BO with the same size/flags has the same CCS layout; images start from UNDEFINED (ANV initialises aux).
- Switch: env `ANV_BIG_BO_CACHE=0` = old behaviour (no rebuild).
- Why this is the root fix at this layer and not a guard: the defect is that a Metal driver hands a fresh kernel object
  to every re-created render target; Metal drivers and Mesa iris recycle exactly this. Root cause 2 (kernel per-page
  cost) remains and is listed separately: it still costs the FIRST appearance of each size.
- 1 GiB cap first: only 12 of 53 parked reused (the 205/245 pair evicted the 103/122 pair); 2 GiB holds the cycle.

## Before/after (cache off = same binary with ANV_BIG_BO_CACHE=0; Playwright Chromium 161, Graphite, DPR 2)
| test | off | on |
|---|---|---|
| bigreuse 2048x1024 4x (alloc+draw+resolve per pass) | 43.6-46.5 ms | **2.3-3.3 ms** (117/120 reused), 0 bad pixels both |
| Gemini load, frames in first 5 s (3 runs) | 17 / 8 / 27 | **97 / 146 / 153** |
| Gemini load, seconds < 30 fps | 5 / 5 / 5 | 4 / 3 / 3 |
| Gemini load, total `v:pin` ms | 3681 / 4599 / 3775 | 2868 / 2321 / 1984 |
| reused / fresh MB (diag build, 2 runs) | 0 / ~4800 | ~2900 / ~2000 |
- Pixels: bigreuse 0 bad (2048x1024, 3072x1536, 1000x777; Clear and DontCare+full-cover, depth LESS); drawbench 4
  modes OK; planebench PASS; rtest all round-clip cases correct; Gemini screenshot renders correctly.
- The remaining ~2-3 slow seconds = first appearance of each size (~2 GB fresh) x root cause 2.

## Reproducibility
- `tools/make-tree.sh DIR` (= webgl-perf `make-perf-tree.sh`: venc recipe gate f3a0aeaa + their 2 patches, then ours),
  `tools/build.sh DIR`. Two fresh trees + clean builds: **d02067c2c91021fb903309fa8cb5269c3e1701aa430ecd83aeba896d63739519** both.
  Marker `ANV_BIG_BO_CACHE` present, diag `ANV_BOLOG` absent. Install name `/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`
  (same file as webgl-perf: this build = their 0d46fe70 + this patch, so it supersedes it), libdrm via `@loader_path`.

## Install (user; opt-in per Chrome launch, no reboot, WindowServer untouched)
```
U=~/hackintosh/usb/browser-gpu-20261219/install-browser-gpu.sh
bash $U pretest          # no sudo: bigreuse + drawbench + planebench + rtest with the staged lib (TEST PASSED)
sudo bash $U install     # sha check, backs up an existing libvulkan_intel_perf.dylib to /var/db/hp-browser-gpu/, self-test
bash $U chrome           # prints: Cmd-Q Chrome, then
open -a "Google Chrome" --env XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
```
Verify: open gemini.google.com/app; the load glow should animate after ~1-2 s instead of ~5 s. `bash $U status`.
## Rollback
- Chrome: Cmd-Q, start normally (system ANV). Fix only off: `--env ANV_BIG_BO_CACHE=0`.
- File: `sudo bash $U restore` (previous file back, or removed).
## Risks
- Up to 2 GiB of freed GPU memory stays allocated for <= 1.5 s after the last free (32 GB machine). Allocation
  failure drains the cache and retries.
- Reused memory is not zeroed (same process only). An app relying on zeroed device memory would see old contents;
  Vulkan does not promise zeroes.

## Root cause 2 (measured, not fixed): kernel first-bind cost per fresh page
- core14: 64 MB fresh = 37 ms, shared 1.9 ms; fresh pages ~1.9 us each beyond the IOKit calls (userptr 0.275 us/page).
  Candidates in the shmem path per page: linuxkpi `shmem_read_folio_gfp` -> `vm_page_grab_valid` (object lock, radix,
  `xg_vm_insert`), run zeroing, sg build, PHYS_TO_VM_PAGE lookups under `xg_vm_mtx`. No existing counter splits it and
  kernel profiling needs root, so a fix now would be a guess.
- Next (needs user install + reboot): a timing build of core14 with per-stage counters in `shmem_get_pages`
  (grab, run alloc, zero, insert, sg, dma map) read via `debug.xegfx_uhold`, then fix the dominant stage
  (e.g. one non-contiguous IOKit allocation per object hole, as userptr does).

## Not done
- Gemini GPU-bound 1.5 s frames after send (user, signed in): not reproduced logged out; to capture: user runs
  `XEMTL_ICD_LIB` build in real Chrome and reports, or a signed-in profile in Playwright (not done: account data).
- MotionMark: no GPU fix; re-run in user's Chrome with nothing else running before drawing conclusions.
- Linear IOSurface render targets (gpu-perf finding 2) and `xemtl-sync-app-surf` commit wait: other levers, untouched.

## Files
- `lib/libvulkan_intel_perf.dylib` (d02067c2), `lib/libdrm.2.dylib` (copy of installed), `patches/anv-big-bo-reuse.patch`
- `install-browser-gpu.sh`; tools: `run.sh`, `mm.mjs` (copy; run.sh runs the one in ~/hackintosh/tools/pw-gpu),
  `telem.sh`, `ebsec.sh`, `bigreuse.m` + binary, `make-tree.sh`, `build.sh`, `gpuinfo.mjs` (pw-gpu)
- `measurements/`: all runs (`*.fps/gt/cpu/eb/ebsec.txt`), `final-gem-{off,on}N`, `rtest-final.txt`
- Source: `~/hackintosh/src/browser-gpu/` (anv = diag tree, rA/rB = reproducible trees)
