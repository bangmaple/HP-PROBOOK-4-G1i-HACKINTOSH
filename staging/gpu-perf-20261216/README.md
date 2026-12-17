# gpu-perf-20261216: GPU audit, benchmarks, and an async video-plane upload fix for "laggy while playing video and scrolling"

Staged only. Nothing is installed. One file changes when you install: `/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver`. The change is a 32-byte jump, a 154-byte code cave and a 1-dword barrier change on top of the installed c666a7c5.

## Ranked findings (measured)

| # | Finding | Measured | Status |
|---|---|---|---|
| 1 | WindowServer waits on the GPU for every video plane it uploads (host-import surface-in is synchronous). | Video + scroll scenario with a second GPU client: frames over 16.7 ms drop from **85–89 % to 2–8 %**. Frame median drops from 19.2–20.4 ms to 10.6–11.5 ms. Surface-in time on the compositing thread drops from about 5.9 ms to 0.27 ms per frame. In the WindowServer samples from play+scroll, up to 11 % of the main thread is this wait. | **Fix staged** (601ea68b), tested in a fresh process |
| 2 | Linear render targets cost 8–11x the GPU time of tiled ones. Every WindowServer composite renders into linear IOSurfaces. | Blended fill: 2.3–3.6 Gpix/s into any linear target vs 28–41 Gpix/s tiled. That is 0.6–0.9 ms per full-screen 1920x1200 layer, and about 2.2–3.2 ms at 3840x2160. Tile4/CCS scanout is on in the accel (`iop_xe_tile4=1`, `iop_xe_ccs=1`) but `tile4_frames=0` and `ccs_frames=0`: the plugin never draws scanout surfaces Tile4. | Not implemented (design change, see below) |
| 3 | The GT clock runs below its request under load. | act 1000–1850 MHz with req/min/max 2250. The core limit reasons show no live limit, only old log bits (thermal, max-turbo). Package was 78–98 °C. | `tools/gt-floor-ab.sh` measures it (sudo). Floor advice below is provisional |
| 4 | The 100–230 ms hitches in the play+scroll captures happen on the WindowServer side. | In timeline rows over 100 ms: pop->mark 2 us and arm->latch 4–10 ms (our pipeline is idle). WindowServer submits late (sig->next up to 159 ms). Census: fence wait max 285.9 ms. The main thread is blocked in `drmSyncobjWait` under `nvmtlSurfaceIn` (finding 1). | Fixed by #1 if this is the cause. Verify with a capture after the reboot |
| 5 | The shader cache persists across reboots. | Cold compile: library 105–114 ms, compute pipeline 101–117 ms. The same source in a new process: 0.2 ms and 2.3–2.6 ms. The caches are `/Library/GPUBundles/xemtl/aircache` (503 MB, 12k files) and `spvcache` (167 MB). | OK. No size cap was found for aircache (spvcache has `XEMTL_SPVCACHE_MAX_MB`) |
| 6 | Staging buffers are not on the hot path. | The census shows `uploads == host-in` and `refused 0`. The synchronous staged path already reuses one buffer per thread (`g_upstage_key`). Only the rare staged-async path allocates per upload. | No change: no gain to measure |
| 7 | Microbenchmarks (installed c666a7c5) | Empty command buffer round trip 9–19 us. 1.8 us per dispatch. FMA 1.9–2.0 TFLOPS at about 1.5–1.7 GHz. Copy bandwidth 60–65 GB/s. replaceRegion 1920x1200 0.9–2.2 ms. New 512x512 surface (create, import, draw) 1.1 ms. Render-to-IOSurface plus CPU readback 1.4 ms. | Baseline in `measurements/` |

### 1. Async host-import surface upload: root cause (proven) and fix
- **Evidence.** In the WindowServer samples taken during play+scroll (`ui-smooth-20261216/capture-20261216-200117`), the main thread shows 444 of 4090 samples in `-[XeMTLTexture nvmtlSurfaceIn] -> nvmtl_surface_host_xfer -> nvmtl_vk_image_xfer_host -> nvmtl_vk_submit_wait_at`:
  - 299 of them are in `vk_common_WaitForFences -> drmSyncobjWait`.
  - 106 are in `vkQueueSubmit`.
  - capture 200102 shows 183 samples and 200212 shows 74.
  - The census counts 205–222 uploads per window, all of them `host-in`. Since c666a7c5 these are the NV12/P010 planes: two per video frame.
- **Why it hurts.** There is one GPU ring. Each wait queues behind Chrome's raster and composite work and WindowServer's previous frame. The more the page scrolls, the longer WindowServer sits in `drmSyncobjWait` before it can composite, so it misses vblanks.
- **What the patch does.** `tools/patch_xemtl_async_hostin.py` makes surface-in (`to_image`) submit without waiting. It uses the binary's own `nvmtl_asyncup_submit_cb` (0xb1560):
  - Upstream added it with patch 0026 (`ThinkBook-14-G7-IAH-Hackintosh/patches/graphics/0026-*`), but nothing calls it in 11f3e8b3.
  - It stores the in-flight handle in `img->up_token`, the same handle the staged async upload (already on in WindowServer through `XEMTL_ASYNC_SURFACE_UPLOAD=1`) uses.
  - Every consumer finishes the handle first: the next upload, readback/surface-out, migration, and `nvmtl_vk_image_destroy`. `-[XeMTLTexture dealloc]` destroys the image before it releases the host import, so the pages outlive the copy. This was checked in the disassembly.
- **Second change.** The post-copy image barrier's dstStage goes from FRAGMENT_SHADER to ALL_COMMANDS, so compute and vertex sampling are also ordered after the copy. Readbacks stay synchronous.
- **Switch.** The driver's own `XEMTL_ASYNC_SURFACE_UPLOAD`. Unset means apps async and WindowServer sync. Our conf sets it to 1, so WindowServer is async too. `=0` brings back the old synchronous path everywhere.
- **Hashes and reproducibility.**
  - Base: c666a7c57c365bfba4e1e699c0774002c8b501375f1b47335e822b92efb6f496 (installed).
  - Patched and ad-hoc signed: **601ea68bfb8109b50b9c61c6014287a458adf296852fb9140d392f4af0f0ec9d**. Two runs of patch then `codesign -f -s -` give the same SHA.
  - The identifier is the same as the base. The patcher checks 10 anchors and refuses any other build. The cave was disassembled and checked with lldb.
- **Tested before install, in a fresh process.** `GB_DRIVER=<file>` makes the bench create its `MTLDevice` from that driver file (`tools/xemtl_load.h`: dlopen + `XeMTLDevice initWithAcceleratorPort:` on NMXAccel), so a patched driver runs without being installed.
  - planebench NV12/P010/BGRA values are OK, async and with `XEMTL_ASYNC_SURFACE_UPLOAD=0`.
  - stress: 2 threads x 2000 new NV12 surfaces, each dropped while its copy is in flight, under GPU load. Values OK.
  - Combined A/B: 3 repetitions each, `measurements/combined-ab-*.txt`.
  - Negative control: the same binary with the submit call removed gives planebench MISMATCH. So the self-test catches a broken copy, and the async path really is taken.

### 2. Linear vs tiled (not implemented)
`gpubench micro` shows the cost is the linear layout, not the memory type. Fill rate is the same into a private buffer, a shared buffer, page-aligned host memory or an IOSurface: 2.3–3.6 Gpix/s. Private or shared *textures*, which are tiled, reach 28–41 Gpix/s.

Today WindowServer composites into linear IOSurfaces and X11 copies linear frames. This probably explains most of the LG 4K ~40 fps: a 4K full-screen layer costs about 2–3 ms GPU, before X11's copy.

The upstream stack has Tile4 and RC-CCS scanout for WindowServer surfaces (accel selectors 2/9/13 and plugin page-off), but here the plugin never marks a surface Tile4. The ThinkBook migration notes (`tools/dl/arc/stack/v1.0.0/docs/MIGRATION-THINKBOOK-20261207.md`) found the same (scanout surfaces never enter `g_t4_scan`) and measured that page-off copies cost 13–20 % fps.

Enabling it is a multi-component change:
- the plugin's scanout detection
- X11/X12 copying from a tiled surface, or bypassing the copy for Tile4 frames
- the Chromium Tile4 corruption history (Fromnowon 0036)

So it is the next big lever, but not a safe binary patch. Suggested first step: a "tiled private copy only for the 3 WindowServer framebuffers" experiment behind a flag, with X11 off.

### 3. GT clock / power (provisional)
- **What was seen.**
  - CoreMonitor sets min = max = 2250 MHz.
  - Under GPU load act is 1350–1850, and 1000–1550 when Chrome and WindowServer load the CPU too.
  - No PL1/PL2 limit is live: PL1 is 1024 W unlocked and `LIMIT_REASONS` shows only log bits.
  - The package runs 78–98 °C, and the GT and CPU share that thermal budget.
- **What it means.** A 2250 floor cannot raise the sustained clock above what pcode grants. It only keeps the GT at its maximum request during light load, which is heat the CPU then cannot use.
- **Provisional advice (not measured):** AC floor 1800 (about the observed sustained ceiling), DC 1200.
- **Measure before changing.** Quit CoreMonitor, then run `sudo bash tools/gt-floor-ab.sh`. It tries floors 800/1200/1500/1800/2250 with the combined scenario plus a GPU load and logs act, temperature, GFLOPS and misses. It restores the floor it found.

### Not done / not verified here
- DELL surface churn and the head-5 copy path.
- PSR/FBC: upstream MMIO reads said PSR1, PSR2 and FBC are off; this was not re-read.
- Cursor plane.
- Async flips: they need tiled buffers.
- A CAMetalLayer frame-pacing harness: `install-ui-smooth.sh status` already gives the WindowServer frame-gap timeline.

## Install (user, one change, this boot)
```
U=~/hackintosh/usb/gpu-perf-20261216/install-gpu-perf.sh
bash $U pretest          # optional, no sudo: runs the full self-test against the STAGED driver in a fresh process
sudo bash $U install     # checks SHAs + patch state, backs up to /var/db/hp-xegfx-honor/XeMTLDriver.pre-asynchostin,
                         # installs (unlink + new file), self-tests in a NEW process; a failure restores at once
# PASS -> REBOOT (WindowServer keeps the old driver until reboot; logout is not enough)
```

## Verify after the reboot
1. `bash $U status` shows PATCHED 601ea68b and a WindowServer start time after the change.
2. `bash $U test` shows TEST PASSED.
3. Play the same 4K video while scrolling, then run `sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh capture`.
   - Expected: the WindowServer sample shows no (or few) `nvmtl_vk_submit_wait_at` under `nvmtlSurfaceIn`.
   - The census fence-wait max should be well under 285 ms.
   - Timeline p90 should be near 17 ms, with fewer rows over 50 ms.
4. If video looks wrong (stale or torn frames), first try `XEMTL_ASYNC_SURFACE_UPLOAD=0` in `/Library/GPUBundles/xemtl/nvrm610.conf` and reboot. That is the old synchronous behaviour, without reinstalling.

## Rollback
`sudo bash $U restore`, then reboot. If WindowServer does not come up, boot the `OpenCore` or `OCSAFE` entry (XeGfx dormant), run the restore line and reboot into OCXE.

## Risks
- **Ordering.** The upload is now ordered only by queue order and barriers, not by a CPU wait. The staged async upload has relied on the same ordering in WindowServer since this boot's ws-async change without problems. The barrier is widened to ALL_COMMANDS.
- **CPU writes after unlock.** If a CPU writer changes a planar surface while its copy is still queued, that frame can show newer content. The next seed change uploads it again. VideoToolbox pools do not rewrite a buffer the compositor still holds.
- **Out of memory.** If `calloc` (18 KB) fails, the command buffer is leaked and that upload falls back to the staged copy.

## Files
- `install-gpu-perf.sh`: pretest / install / restore / test / status / bench.
- `bundle/XeMTLDriver`: patched driver 601ea68b.
- `tools/patch_xemtl_async_hostin.py`: the patcher (`--check FILE`).
- `tools/gpubench.m` and `tools/gpubench`: micro / compile / combined / load / stress. Source copy: `~/hackintosh/src/gpu-perf`.
- `tools/planebench.m` and `tools/planebench`: the video-path planebench with the `GB_DRIVER` loader.
- `tools/xemtl_load.h`: the `GB_DRIVER` loader.
- `tools/gt-floor-ab.sh`: GT floor A/B (sudo).
- Build: `clang -fobjc-arc -O2 -o gpubench gpubench.m -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo -framework IOKit` (planebench: same flags, `-O1`).
- `measurements/`: combined A/B (3 reps), micro + compile on the installed driver.
