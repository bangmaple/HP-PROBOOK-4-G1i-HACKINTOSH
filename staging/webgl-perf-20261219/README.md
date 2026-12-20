# webgl-perf-20261219: per-draw CPU overhead in XeMTL + ANV (draw-call-heavy WebGL is CPU-bound)

Status (2026-12-19 ~04:00): root cause PROVEN, fix STAGED and tested in fresh processes and in Playwright Chromium.
Nothing installed. The fix is in ANV (Mesa source, our reproducible tree), not in XeMTL: one NEW file
`/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib` (sha `0d46fe70...`), used only by processes started with
`XEMTL_ICD_LIB=<that file>` (XeMTL's existing ICD switch). System ANV, XeMTLDriver, WindowServer untouched.

## Result summary
| test (30000 draws/frame) | before (our unmodified ANV f3a0aeaa) | after (perf 0d46fe70) | gain |
|---|---|---|---|
| drawbench vbytes (Aquarium pattern), end-to-end draws/s | 0.93 M (32.4 ms/frame) | 2.17 M (13.8 ms) | **2.3x** |
| drawbench bytes (VS+FS bytes every draw) | 0.83 M (36.0 ms) | 1.74 M (17.3 ms) | **2.1x** |
| drawbench offset (setBufferOffset every draw) | 0.87 M (34.5 ms) | 2.24 M (13.4 ms) | **2.6x** |
| drawbench static (no state change) | 3.11 M (9.7 ms) | 4.92 M (6.1 ms) | 1.6x |
| CPU encode us/draw (avg), vbytes / bytes | 0.533 / 0.653 | 0.333 / 0.435 | 1.6x / 1.5x |
| GPU part of a frame, vbytes / bytes | 15.8 / 16.4 ms | 4.2 / 3.8 ms | 3.8x / 4.3x |
| **WebGL Aquarium 30000 fish, Playwright Chromium 161 (ANGLE Metal, 1600x900)** | 22-25 fps (median, 2 runs) | **34 fps** (2 runs) | **+40-50 %** |
| pixels: drawbench every cell, rtest, planebench, gpubench combined/micro | OK | OK (identical image hashes / identical rtest output) | |

Medians of 3 alternating runs (`measurements/drawbench-ab.txt`). The system ANV 5e8680b7 measures the same as our
unmodified f3a0aeaa (same table). Proven = measured here; the user's own Chrome is expected to gain like the
Playwright Chromium (same ANGLE path), not measured (needs the file installed: the GPU sandbox reads only
/Library/GPUBundles).

## Symptom (user Chrome, 12-19 03:1x)
- WebGL Aquarium (one draw per fish): 1000 fish 60 fps, 15000 33.8 fps, 30000 25.9 fps.
- GT 40-45 % idle (RC6), Chrome GPU process ~79 % CPU. `sample-aquarium30k-chrome-gpu.txt`.

## Step 1: what the Chrome sample says (main thread of the GPU process, 3610 samples)
- `-[XeMTLRenderCommandEncoder drawIndexedPrimitives:...]` 1284 (36 %): ANV `gfx125_CmdDrawIndexed` 682,
  `nvmtlBindSamplerPipeline` (descriptor snapshot + bind) 177, `nvmtlVertexInputs` 53, objc retain/release.
- `setVertexBytes/setFragmentBytes` (`nvmtlBindBytes`) ~150.
- `-[XeMTLCommandBuffer commit]` 679 (19 %), of which **946 samples in the whole main thread are
  `pthread_cond_wait` at `nvmtlSubmitWithEvents+6685` (0x783ad)** = 26 % of the main thread asleep in commit.
  Disassembly: that loop waits for the command buffer's completion flag (+0x23c9). It runs only for a buffer that
  writes an IOSurface in a non-WindowServer process with the app-surface sync on (`/private/tmp/xemtl-sync-app-surf`,
  created at boot by `org.hp.xegfx-tune`: "non-WindowServer IOSurface commits wait for GPU completion (kernel lacks
  implicit fences 0021/0022)"). The WebGL canvas is an IOSurface, so every WebGL frame waits for the GPU before
  Chrome can record the next one: CPU and GPU run in series (frame = CPU + GPU instead of max(CPU, GPU)).
  This is not a per-draw cost; noted as a separate lever (see "Not done").
- Chrome's own code (ANGLE/command decoder, symbols stripped) is most of the rest.

## Step 2: host microbenchmark `tools/drawbench` (no Chrome)
ANGLE's pattern: one `drawIndexedPrimitives` per object, same pipeline / vertex buffer / index buffer / texture /
sampler, only the default-uniform bytes change (`setVertexBytes` 192 B + `setFragmentBytes` 64 B). 30000 draws per
frame into a 1200x900 RGBA8 target, every object a 4x4 px quad in its own 6x6 cell; the last frame is read back and
every cell's centre and background pixel is compared with the CPU-computed colour (exit 0 = OK).

Installed driver (XeMTL 601ea68b + system ANV 5e8680b7), idle machine:

| mode | encode us/draw | draws/s (encode) | frame ms (encode + GPU) | pixels |
|---|---|---|---|---|
| static (no state change) | 0.226-0.251 | 4.0-4.4 M | 9.0-9.8 (6.8-7.5 + 2.2) | OK |
| offset (setVertex/FragmentBufferOffset) | 0.424 | 2.36 M | 23.5 (12.7 + 10.8) | OK |
| bytes (ANGLE default uniforms) | 0.533-0.62 | 1.6-1.9 M | 27-32 (16-18.5 + 11-13.6) | OK |
| vbytes (vertex bytes only) | 0.576 | 1.74 M | - | OK |

- Apple's own drivers do several million draws/s for this pattern; our static path (4 M/s) is in that range, the
  state-change path is 2-2.5x slower than our own floor.
- The `sample` of drawbench (`measurements/sample-bytes-installed.txt`) has the same hot spots as Chrome:
  ANV `gfx125_CmdDrawIndexed` 35 % of the encode time, XeMTL `nvmtlBindSamplerPipeline` 21 %, `nvmtlBindBytes`
  17 %, objc retain/release ~18 % spread over draw/bytes. So the bench reproduces the Chrome profile.
- GPU side: per draw the batch carries only 2x `3DSTATE_CONSTANT_ALL`, 2x `3DSTATE_BINDING_TABLE_POINTERS_VS/PS`
  and `3DSTATE_SAMPLER_STATE_POINTERS_PS` (`INTEL_DEBUG=bat`, 3 draws): the command stream is already lean.

## Step 3: reproducibility gate
- XeMTLDriver: NOT reproducible from any tree we have. The installed 601ea68b is upstream Arc140T v1.0.0
  (11f3e8b3, built from the upstream author's private `plugin-7d51` tree) + our binary patches (c666a7c5, 601ea68b).
  `NvGfx-stab/plugin` and `WTLIntelGfx/plugin` are related sources (same functions) but not the build source. So any
  XeMTL change is a binary patch with anchors (as gpu-perf-20261216 did).
- System ANV 5e8680b7: not reproducible from our trees (different origin, nvk-gaming-analysis README).
- Our ANV tree (video-encode-20261215 recipe: `make-tree.sh` + `build-mesa-venc.sh`) is reproducible against the
  installed `libvulkan_intel_venc.dylib` f3a0aeaa (gate below), and XeMTL accepts it as its ICD through its own
  `XEMTL_ICD_LIB` switch (drawbench: same speed, same pixels as the system ANV).
  Gate run 12-19: `make-tree.sh` -> `gate/mesa`, `build-mesa-perf.sh gate/mesa gate/build` (tree must be named `mesa`,
  build dir its sibling: meson writes `../mesa/src/...` into assert strings) -> **f3a0aeaa... bit-for-bit = installed
  venc ANV**. Gate PASSED for ANV. All ANV changes below are on top of that tree.

## Step 4: root cause (proven by A/B on the installed stack, no code change)
How a Metal `setVertexBytes` reaches the GPU on this stack (installed XeMTL disassembly, `nvmtl_vk_cmd_bind_set`
0x4c100): XeMTL copies the bytes into a per-command-buffer ring and binds Metal buffer slots as Vulkan
**dynamic storage buffers** (`nvmtl_dyn_ssbo_on()` -> 10 dynamic offsets per bind). A new `setVertexBytes` is a new
dynamic offset, and XeMTL calls `vkCmdBindDescriptorSets` only when an offset really changed (it already filters
redundant binds). That is the right Vulkan pattern. The cost is in ANV:
- ANV gives every dynamic buffer a **binding-table slot** (`binding_should_use_surface_binding_table`), so the dynamic
  offset is baked into a RENDER_SURFACE_STATE. Each new offset = a new surface state + a whole new binding table,
  and `anv_cmd_buffer_bind_descriptor_set` marks the **descriptors** of the stages dirty (all graphics stages: XeMTL's
  set layout uses `VK_SHADER_STAGE_ALL`). At the draw: `emit_binding_table` + `emit_dynamic_buffer_binding_table_entry`
  + `anv_fill_buffer_surface_state` + `emit_samplers` on the CPU, and `3DSTATE_BINDING_TABLE_POINTERS_VS/PS` +
  `3DSTATE_SAMPLER_STATE_POINTERS_PS` on the GPU, for every draw, for both stages even when only the vertex bytes moved.
- Proof: ANV's own upstream switch `anv_always_bindless=true` (driconf, env var) takes buffers out of the binding table
  (dynamic offsets then live only in the push constants). Same binary, same process type, drawbench 30000 draws:

  | mode | frame ms before -> after | GPU part ms | encode us/draw (median) | pixels |
  |---|---|---|---|---|
  | vbytes (Aquarium pattern: per-fish VS uniforms) | 24.0 -> 14.5 | 10.7 -> 2.8 | 0.362 -> 0.301 | identical fnv, OK |
  | bytes | 28.0 -> 22.6 | 11.1 -> 7.8 | 0.467 -> 0.389 | OK |
  | offset | 24.2 -> 18.5 | 10.9 -> 7.4 | 0.361 -> 0.295 | OK |
  | static | 8.8 -> 8.4 | 2.1 -> 1.9 | 0.139 -> 0.136 | OK |

  So the per-draw binding-table rebuild is the root cause of most of the GPU time per draw (10.7 ms of 30000 draws
  -> 2.8 ms) and ~17 % of the CPU encode time. `anv_always_bindless` itself is NOT the fix: it also moves every
  texture and sampler of every XeMTL shader (WindowServer included) to bindless access.
- Second, smaller cost (proven, 8 % of median encode): batch buffers <= 1 MB come from ANV's slab allocator; a slab
  BO goes back to its slab, not to the batch BO pool, and an empty slab is freed. With one large command buffer per
  frame, every frame creates and frees 2 MB slab BOs (`i915_gem_create` + `drmNmxMmap` ioctls in the sample; on this
  kernel each new GEM object also pays page allocation and first-bind pinning). `ANV_DEBUG=no-slab`: vbytes encode
  median 0.374 -> 0.345 us/draw (3 runs each, consistent).

## Step 5: the fix (ANV source, our tree)
`patches/anv-dynbuf-push-only.patch` (3 files, no behaviour change for non-dynamic descriptors):
1. `anv_nir_apply_pipeline_layout.c` `binding_should_use_surface_binding_table`: a dynamic buffer that supports
   bindless access never takes a binding-table slot. It is read through its descriptor address + the dynamic offset
   from the push constants (ANV's existing bindless path; with TB 0025 its pushed range is still pushed).
2. `anv_cmd_buffer.c` `anv_cmd_buffer_bind_descriptor_set`: on the graphics bind point, a dynamic-offset-only change
   sets a new `dynamic_offsets_dirty` mask instead of `descriptors_dirty` (a new set or push set still dirties
   descriptors as before; compute is unchanged).
3. `genX_cmd_draw.c` `cmd_buffer_flush_gfx_pointers`: dynamic_offsets_dirty stages get their push constants
   re-emitted; a stage whose binding table still holds a dynamic buffer (bindless not supported for it) is also marked
   descriptors-dirty, so correctness never depends on (1). `genX_cmd_buffer.c` `flush_binding_mode`: the legacy push
   block (which carries the dynamic offsets) is refreshed when dynamic_offsets_dirty is set.
4. `anv-batch-bo-no-slab.patch` (`anv_slab_bo.c`): batch-buffer-pool BOs (`ANV_BO_ALLOC_BATCH_BUFFER_FLAGS`) are no
   longer slab entries, so a freed batch BO goes back to the pool's free list and is reused by the next command buffer
   instead of the slab being freed and re-created (gem_create + mmap) every frame. The internal batch flags
   (trivial batch, allocated once) still use the slab. Upstream's own comment in `anv_bo_pool_free` notes that slab
   BOs bypass the pool.

### A regression found and fixed during testing
The first build took dynamic buffers out of the binding table for compute shaders too: `gpubench micro` 1000
dispatches went from 1.8-1.9 to 2.9-3.0 us each (GPU+submit), 3 runs. (1) is now limited to graphics stages
(`mesa_shader_stage_is_graphics`); after that: 1.78-1.84 us (gate 1.78-3.6), dispatch encode CPU 0.83 us vs 1.4-2.5.

### Not changed, measured
- XeMTL's own per-draw work (objc retain/release, `nvmtlBindSamplerPipeline` -> `nvmtl_vk_cmd_bind_set` snapshot,
  `nvmtlBindBytes` ring) is ~55 % of what is left of the encode time. XeMTL has no reproducible source build here, so
  it was not patched (a binary patch of ARC/ObjC code paths is not a safe change). Next lever if more is needed.
- XeMTL's set layout uses `VK_SHADER_STAGE_ALL` for both the vertex set and the fragment set. With the fix that no
  longer costs binding tables, only a push-constant re-emit for the other stage.

## Step 6: reproducibility
- `tools/make-perf-tree.sh DIR` = venc recipe (`make-tree.sh`) + the 2 patches; `tools/build-mesa-perf.sh DIR/mesa
  DIR/build ABS_OUT/libvulkan_intel_perf.dylib /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`.
- Builds: incremental (perf3) and clean (`perf/buildB`) both **0d46fe709f3a952f4942fdc0748d1bb5968e3caf79ee0ab2cb21e0b2fac2f341**.
  From-recipe build (`make-perf-tree.sh` fresh dir, clean build): **0d46fe70... identical**. Reproducible.
- Toolchain: video-encode-20261215 (py312, meson venv, SDK 26.5, min 14.4, `-ffile-prefix-map`), ad-hoc signed,
  install name `/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`, libdrm through `@loader_path` (the installed
  libdrm.2.dylib beside it), 10918 NULL-bound entrypoints, 0 flat lookups. Same codec set as the venc build.

## Install (user; nothing changes for any process that does not opt in)
```
U=~/hackintosh/usb/webgl-perf-20261219/install-webgl-perf.sh
bash $U pretest          # no sudo: staged ANV in fresh processes, pixel checks (TEST PASSED expected)
sudo bash $U install     # sha check, copies ONE new file to /Library/GPUBundles/xemtl/, self-test, removes it on failure
bash $U chrome           # prints: Cmd-Q Chrome, then
open -a "Google Chrome" --env XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
```
No reboot. Then open webglsamples.org/aquarium with 30000 fish: expected ~34 fps instead of ~26.
`bash $U status` lists the Chrome helpers that have the new ANV mapped.

Later, only after Chrome has run well on it for a while, system-wide (WindowServer too, reboot) would be the line
`XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib` in `/Library/GPUBundles/xemtl/nvrm610.conf`.
NOT tested: that XeMTL applies the conf before it loads the ICD (expected from the conf loader, which setenv's every
`XEMTL_*` line at driver load). Do that as its own change in its own boot.

## Rollback
- Chrome: Cmd-Q and start it normally (system ANV again).
- File: `sudo bash $U restore` (removes the one file).

## Risks
- The new ANV is our build of the venc tree (same patch series as the system ANV, different origin): it has been
  used by drawbench, gpubench, planebench, rtest and Chromium/Aquarium here, not for hours of daily use. The opt-in
  per launch keeps WindowServer off it.
- Change (1) moves graphics dynamic buffers to ANV's bindless path (descriptor address + push-constant offset). That
  path is upstream code (used by every `anv_always_bindless` user), and pixel checks pass, but it is new for XeMTL
  shaders. Compute is unchanged.

## Not done / other levers (measured, not fixed here)
- **Commit wait (largest end-to-end lever in Chrome)**: 26 % of Chrome's GPU-process main thread sleeps in
  `-[XeMTLCommandBuffer commit]` (0x783ad) because `/private/tmp/xemtl-sync-app-surf` makes every app commit that
  writes an IOSurface (the WebGL canvas) wait for the GPU. CPU and GPU then run in series. The flag exists because the
  kernel lacked IOSurface implicit fences (0021/0022); whether the current XeGfx core has them was not checked.
  Removing it is a correctness decision (stale-frame bugs), not part of this fix.
- XeMTL per-draw ObjC overhead (see Step 5).
- Mesa disk cache path side finding (gemini-gpu README) also applies to this build.

## Files
- `lib/libvulkan_intel_perf.dylib` (0d46fe70), `lib/libdrm.2.dylib` (unchanged copy of the installed one, for pretest).
- `patches/anv-dynbuf-push-only.patch`, `patches/anv-batch-bo-no-slab.patch`.
- `tools/drawbench.m` + binary (`clang -fobjc-arc -O2 -o drawbench drawbench.m -framework Metal -framework Foundation
  -framework IOKit`), `tools/xemtl_load.h`, `tools/aq.mjs` (Aquarium in Playwright Chromium, run from a dir with
  pw-gpu's node_modules), `tools/make-perf-tree.sh`, `tools/build-mesa-perf.sh`, `tools/relink-perf.sh`,
  `tools/rebuild-perf.sh`. Source copies: `~/hackintosh/src/webgl-perf/`.
- `measurements/`: drawbench A/B, gpubench micro/combined, planebench, rtest (gate vs perf), drawbench sample,
  Aquarium screenshots (both correct).
- `install-webgl-perf.sh`, `SHA256SUMS`.
