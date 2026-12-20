# gpu-shader-20261219: why three.js bloom and MotionMark Design are GPU-slow (and Images stalls)

Status (2026-12-19 ~12:15): three root causes PROVEN in ANV and fixed in our ANV tree. The fix is staged as an updated
`libvulkan_intel_perf.dylib` (same opt-in `XEMTL_ICD_LIB` path as webgl-perf/browser-gpu). It is reproducible
(v1 fefbafa0, now **v2 cfe72216**, see v2 section) and tested in fresh processes and Playwright Chromium. **Nothing installed.** XeMTL is unchanged: no
XeMTL defect was found for these two problems. MotionMark Images is NOT a shader/GPU-side problem (kernel first-bind, see below).

Base: core15 ac64dc48 loaded, XeMTL 4acde32e, flag off, installed perf ANV d02067c2 (browser-gpu).

## v2 (2026-12-19 ~13:50): cfe72216, replaces v1 fefbafa0 (which the user installed)
User report on v1 (Chrome 159, full MotionMark suite): Design up, but Suits 1061 -> 326/191 (shadow on) / 133 (off); bloom no gain.
- **Suits regression: PROVEN, caused by fix 2, fixed.** Chrome 159 through Playwright (`EXE=` in `tools/mm2.mjs`, temp profile),
  Suits ramp:
  - default flags: base d02067c2 2431/2264/2228, v1 3034/3295/3143, fix1 off ~2990, fix2 off ~2900, shadow off ~3018: no regression.
  - with the user's flags `--enable-zero-copy --enable-gpu-rasterization --ignore-gpu-blocklist`: base 3412/3430,
    **v1 2393/216**, v1 with fix 2 off 3507/3019. With zero-copy, Chrome clears many raster-tile IOSurfaces (up to 3840x544)
    per frame. Every compute clear costs a 3D <-> GPGPU pipeline switch with a full stall, so >= 256x256 was far too low.
  - Fix: compute clears only for linear images >= 4 Mpix (full-screen 4K canvases: 3840x1648 = 6.3 Mpix still gain ~1.1 ms).
    v2, user flags: **2790/3082/2748** vs base 2473/2245/1505 in the same session (`measurements/suits-chrome159-*`).
  - Chromium 161 (default flags) Suits ramp showed no difference in any variant (noise 1600-3100).
- **Bloom in Chrome 159: fix 1 does trigger.** INTEL_MEASURE in Chrome 159 with the user's flags: slow colour clears 99 -> 15,
  RGBA16F get CCS. Fresh-profile Chrome 159: **base 36-37 fps -> v2 53-54 fps** (GT up to 2250 MHz).
  The user's Chrome GPU process does map libvulkan_intel_perf.dylib (lsof). Why the user saw 32 fps either way is NOT proven.
  Measured differences: the user's runs had GT at 1350-1900 MHz with the PL4 limit bit, other GPU clients (RustDesk screen
  capture, other tabs, WindowServer at 4K), and the user's own profile. Suggested re-check: quit RustDesk, a single tab, then compare.
- Install: `sudo bash install-gpu-shader.sh install` backs up fefbafa0 to `/var/db/hp-gpu-shader2/`; `restore` puts fefbafa0
  back. d02067c2 is still in `/var/db/hp-gpu-shader/` from the v1 install. v1 patch kept as `patches/anv-gpu-shader-v1-fefbafa0.patch`.
- Reproducible: two fresh trees + the dev tree: **cfe72216e0205565d379eb7593e0ccfbc73c65c07f6127e4707d7a01548eaeaa**. Pretest: TEST PASSED.

## Summary (v1 text; fix 2 threshold is now >= 4 Mpix)
| # | Cause | Evidence | Fix (switch) | Result |
|---|---|---|---|---|
| 1 | Every RGBA16F render target loses CCS compression and fast clears. XeMTL creates private textures MUTABLE_FORMAT with no format list. ANV then treats a 64bpp STORAGE image as "may be viewed R64 for 64-bit image atomics", which needs software detiling, so aux gets disabled. But XeMTL never enables `shaderImageInt64Atomics` | ANV image log: `fmt 97 usage 0x9f flags 0x8 ... aux 0 fl -1`; `int64 image atomics enabled 0`. INTEL_MEASURE: "slow color clear" 3.3 ms/frame in bloom | ANV: disable aux for that case only when the device enabled `shaderImageInt64Atomics` | RGBA16F now `aux 4` (CCS_E). Zero clear of 3840x1648 RGBA16F: 1.07 ms -> **0.013 ms**. Blur/high-pass passes ~45 % shorter (less bandwidth) |
| 2 | Linear clears (Chrome clears the WebGL/compositor IOSurface every frame via a clear-only pass = vkCmdClearColorImage) go through the 3D pipeline, which writes LINEAR memory at only ~15 GB/s | `linclr`: 3840x1648 BGRA8 IOSurface clear 1.57-1.77 ms (16 GB/s). BLORP compute variant 0.58-0.60 ms (42-43 GB/s). Pixels identical | ANV: vkCmdClearColorImage on big single-sample LINEAR images uses BLORP's compute variant (upstream already runs compute BLORP on the render queue; TRANSFER_WRITE barriers already flush the data port) | **2.7-3x** faster linear clears |
| 3 | All 3D rendering into IOSurfaces is into LINEAR memory: blended fill 3.5 Gpix/s vs ~30 tiled. Not caused by PAT or MOCS: both A/B tested, no change. MotionMark Design draws its text (hundreds of blended glyph draws) into a 3840x480 linear IOSurface with LOAD | gpubench: `fill (blend) into IOSurface` 3.5 Gpix/s, private texture 26-31. ANV render-pass log: Design = `c0 3840x480 s1 linear load 0(LOAD)`. INTEL_MEASURE: glyph shader 0x820d734b = ~3.7 ms/frame at complexity 150 | ANV: draw-heavy passes on big LINEAR colour attachments render into a Tile4 shadow. Copy-in on LOAD (3D), copy-out on STORE with the compute variant. The shadow is synced before any draw that reads input attachments (XeMTL fbfetch). Used only when the image's previous pass had >= 4 draws (LOAD) or >= 2 (clear/don't-care). `ANV_LINEAR_SHADOW=0` = off | IOSurface blended fill **3.5 -> 23.6 Gpix/s**. Sample into IOSurface 0.59 -> 0.13 ms/layer. Design score **4-38x** (below) |

Measured but NOT fixed (not GPU-shader causes, details below):
- MSAA depth "HiZ CCS WT + MSAA unsupported before Xe2": a hardware workaround in upstream, so the clear stays slow (~1.3 ms/frame in bloom).
- Non-zero clear colours (e.g. three.js clears to 0,0,0,1) stay slow on images with an incomplete view-format list (XeMTL passes no `VkImageFormatListCreateInfo`). The proper fix is in XeMTL (pass the format list): a binary patch of image creation, not attempted.
- ANGLE's MSAA->IOSurface resolve is a 4-vertex blit draw (fs 0x...0039c5fe, loop over samples, ~3 ms/frame into linear). It is single-layer, so the shadow does not pay off for it (copy cost ~2.2 ms at 4K). That leaves it with the linear-write cost.
- Images: renderer CPU + kernel fresh-page allocation (core15 counters: one 30 s ramp run = 2059 fresh shmem objects, 184k pages, 906 ms get_pages, of which **IOKit page allocation 618 ms = 1.48 us/page**). That is root cause 2 of browser-gpu/core15 (kernel), not touched here.

## Evidence trail (how)
- `tools/run.sh` / `tools/mm2.mjs` (pw-gpu `mm.mjs` + `WIN`, `INIT_JS`), `tools/chrun.sh` (Chromium directly, stderr captured).
- Per-pass GPU time: Mesa's own **`INTEL_MEASURE=draw,file=...`** works through XeMTL (CSV per draw/blorp op with fs hash).
  `tools/imsum.sh CSV N` sums per op. `tools/gpuframe.sh` gives GPU ms/frame. ISA: `INTEL_DEBUG=fs`; measure prints the low 32 bits of `src_hash`.
- Baseline bloom frame (perf ANV d02067c2, 3840x1648, AA canvas, sum ~20.9 ms GPU): resolve blit 3.55, slow colour clears 3.26,
  linear clears 2.97, OutputPass into 4x MSAA 2.69, slow depth clears 2.08, bloom blend 1.5, blur ~1.6, high-pass 0.96, scene 1.0.
- With the fix (one run, Cinebench running, GT throttled): ~14.4 ms/frame. Slow colour clears 1.6, blur 0.6, high-pass 0.5.
- `measurements/` holds every fps/gt/cpu/eb log. `bloom-gpuframe-ab*.txt`, `bloom-fps-ab.txt`, `motionmark-ab.txt`.
  Screenshots: `bloom-fix.png`, `design-fix.png` (both render correctly).
- Shader quality (task item): the blur shader (fs ...a7797ce6) compiles to SIMD16 179 instr, 6 samples, 9 scalar uniform block
  loads (ANGLE default uniforms via XeMTL buffers instead of push constants), 0 spills. The pass is bandwidth-bound: its time
  fell ~45 % with CCS alone. Translator code quality is not the bottleneck. NOT done: a side-by-side native-Mesa GLSL compile (no glslang here).
- Ruled out by A/B (`ANV_TEST_PAT_WB`, `ANV_TEST_MOCS_INT` in `patches/diag-only.patch`): coherent PAT and write-through
  external MOCS are not why linear rendering is slow (blit fill rose 35 -> 49 GB/s with WB-incoherent PAT, but linear RT fill stayed 3.5 Gpix/s).

## Before / after (Playwright Chromium 161, window 1920x1024 @2x, perf ANV d02067c2 vs this build)
| test | before | after |
|---|---|---|
| bloom, GPU ms/frame (INTEL_MEASURE, 2 alternating rounds) | 30.2 / 27.4-28.0 | **22.0-22.5** (shadow off: 21.8-23.0) |
| bloom fps, 3 alternating rounds, GT held ~1550 MHz (thermal), RustDesk capturing | 33 / 31 / 31 | **36 / 36 / 36** |
| bloom fps, single runs at GT 1850-2250 MHz (earlier, quiet) | 43-44 | 56-57 (fix 1+2 only) |
| MotionMark Design ramp (2 rounds) | 11.8 / 55.9 | **452 / 216** |
| MotionMark Images ramp (2 rounds) | 207 / 351 | 323 / 368 (noise, not GPU-bound: RC6 ~47 %) |
| linear IOSurface clear 3840x1648 | 1.57-1.77 ms | 0.58-0.64 ms |
| IOSurface blended fill (gpubench, 20 layers) | 3.5 Gpix/s | 23-24 Gpix/s |
- Expectation for the user's Chrome 159 (same ANGLE/Graphite path): bloom +12-30 % depending on GT clock, Design several x.
  Not measured there: it needs the file installed (the GPU sandbox reads only /Library/GPUBundles).
- Pixels: pretest = bigreuse 3 sizes 0 bad, drawbench 4 modes OK (+2 with shadow off), planebench PASS, rtest all 8 cases
  right, `linclr` (every IOSurface pixel after clear; clear + LOAD/blend in one command buffer, 20 rounds; shadow on/off) OK.
  `gpubench micro` runs. `gpubench combined/stress` not re-run.

## Fix: `patches/anv-gpu-shader.patch` (ANV, 7 files; on top of browser-gpu's tree)
1. `anv_image.c` `anv_image_choose_isl_surf_usage(..., bool image_int64_atomics)`: the software-detiling / aux-disable rule for
   64bpp storage images applies only if the device enabled `shaderImageInt64Atomics` (format queries pass true, unchanged).
2. `anv_blorp.c` `anv_CmdClearColorImage`: compute BLORP for LINEAR single-sample images >= 256x256 on a compute-capable queue.
3. Linear shadow: `anv_linear_shadow_view/destroy` (`anv_image.c`, Tile4, no aux, one per view format, own lock, freed with the
   image), `anv_linear_shadow_copy` (`anv_blorp.c`), `linear_shadow_begin` + `genX(cmd_buffer_linear_shadow_sync)`
   (`genX_cmd_buffer.c`), fbfetch sync + draw count (`genX_cmd_draw.c`). Skipped for: multiview, layers != 1, secondary
   command buffers, suspend/resume, LOCAL_READ layout, MSAA, mips/arrays, render area < 512x512, and passes whose previous pass on
   the image drew little. Flushes: RT+HDC flush, texture invalidate and CS stall before copy-in; RT flush and texture invalidate
   before copy-out; HDC/untyped flush, texture invalidate and CS stall after copy-out.
- Why these are root fixes: (1) removes a restriction whose only purpose (64-bit image atomics) is impossible on the device as
  created. (2) and (3) avoid the 3D pipeline's linear write path, whose cost is a measured property of this GPU. (3) is what
  native drivers achieve by giving IOSurfaces/scanout buffers a tiled layout. Here the IOSurface must stay linear for
  WindowServer/CPU readers, so ANV keeps a tiled working copy.

## Reproducibility
- `tools/make-tree.sh DIR` (= browser-gpu `make-tree.sh`, gate d02067c2, rebuilt bit-for-bit here first) + this patch.
  Then `tools/build.sh DIR`.
- Two fresh trees + clean builds and the incremental dev build: **fefbafa034b00495b6c636569c3f5bba2d99e5601e3e51441b511da447e63a14** (all three).
- Install name `/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`, libdrm via `@loader_path`. The diag build (`patches/diag-only.patch`:
  `ANV_DIAG_CLEAR/IMAGE/RP/LS`, `ANV_TEST_PAT_WB/MOCS_INT`) is not part of the staged lib.

## Install (user; opt-in per Chrome launch, no reboot, WindowServer untouched)
```
U=~/hackintosh/usb/gpu-shader-20261219/install-gpu-shader.sh
bash $U pretest          # no sudo: bigreuse, drawbench, planebench, rtest, linclr (shadow on/off) -> TEST PASSED
sudo bash $U install     # sha check, backs up the current libvulkan_intel_perf.dylib (d02067c2) to /var/db/hp-gpu-shader/, self-test
# Cmd-Q Chrome, then:
open -a "Google Chrome" --env XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
```
Verify: three.js unreal_bloom fps (was 32.5), MotionMark Design (was 120), `bash $U status`. Watch for stale/half-drawn
regions in Chrome UI or WebGL canvases (the shadow path).
## Rollback
- Shadow only: relaunch Chrome with `--env ANV_LINEAR_SHADOW=0` (fixes 1+2 stay).
- Whole lib: `sudo bash $U restore` (d02067c2 back), Cmd-Q Chrome. Or just start Chrome without `XEMTL_ICD_LIB`.
## Risks
- Shadow memory: one Tile4 copy per big linear image that sees draw-heavy passes (4K BGRA ~25 MB each), freed with the image.
- The shadow is a new path for IOSurface rendering. Covered: LOAD/CLEAR/DONT_CARE, STORE/DONT_CARE, partial render areas,
  fbfetch (synced before the draw), in-pass clears. Not covered: an app sampling the attachment as a plain texture inside
  the pass. Metal forbids it, but XeMTL's feedback-loop layout would allow it; it would read the pre-pass contents.
- The draw-count heuristic can pick wrong (the shadow costs ~2.2 ms at 4K with LOAD); worst case = slower than before for such passes.
- CCS on RGBA16F storage images: storage writes to CCS_E images are normal ANV behaviour on Gfx12.5. XeMTL already
  allocates CCS space for them ("ccs: private image ...").

## Next levers (measured, not done)
- XeMTL: pass `VkImageFormatListCreateInfo` (allows any-colour fast clears; ~1.6 ms/frame in bloom).
- Kernel (core15 counters): IOKit page allocation 1.48 us/page dominates fresh-BO first bind (MotionMark Images stalls, Gemini load).
- MSAA depth slow clear (HiZ CCS WT + MSAA HW WA): consider HIZ without WT for non-sampled MSAA depth.

## Files
- `lib/libvulkan_intel_perf.dylib` (fefbafa0), `lib/libdrm.2.dylib` (copy of installed), `install-gpu-shader.sh`, `SHA256SUMS`.
- `patches/anv-gpu-shader.patch` (staged), `patches/diag-only.patch` (measurement build only).
- `tools/`: `make-tree.sh`, `build.sh`, `rb.sh` (incremental), `run.sh`, `telem.sh`, `ebsec.sh`, `chrun.sh`, `mm2.mjs`, `imsum.sh`,
  `gpuframe.sh`, `linclr(.m)` (`clang -fobjc-arc -O2 -o linclr linclr.m -framework Metal -framework Foundation -framework IOSurface`).
- Source: `~/hackintosh/src/gpu-shader/` (`dev` = working tree, `rA`/`rB` = reproducible trees, `diag-vulkan` = diag sources).
