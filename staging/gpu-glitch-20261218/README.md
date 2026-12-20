# gpu-glitch-20261218: Chrome omnibox dropdown flickers white (stale rectangle)

Status (2026-12-19 02:15): 601ea68b async upload DISPROVEN as cause on this machine; root cause not found; no patch staged. See steps 5-7. Bug 2 (round clips as squares) added in step 7.

## Symptom

- Chrome 159, typing in the URL box: the suggestion dropdown flickers white, not every keystroke.
- Screenshot `~/Desktop/Screenshot 2026-12-18 at 22.36.08.png` (region capture, 2x HiDPI, 1270x306 px):
  the highlighted grey row (y 88-168 px) has a white block at its top-left, about x 198-603, y 88-110 px
  (about 405x22 px = 203x11 pt). The block starts exactly at the row's top-left corner and ends at the right
  end of the text "sdsd - Google Search".
- White = the popup's un-highlighted background, i.e. an OLDER state of that region. So the bad pixels are
  stale content, not garbage. screencapture saw it, so it is in composited window content, not scanout/FBC.

## Live state at investigation time (2026-12-19)

- XeMTLDriver installed = `601ea68b...` (gpu-perf-20261216 async host-import surface-in).
- `/Library/GPUBundles/xemtl/nvrm610.conf` = `XEMTL_ASYNC_SURFACE_UPLOAD=1`.
- Flags in /private/tmp (made by org.hp.xegfx-tune at boot): `xemtl-ws-nowait`, `xemtl-sync-app-surf`.
- WindowServer pid 204 started 22:15:28 (boot); Chrome started 22:25.
- Chrome GPU process: `--type=gpu-process --enable-gpu-rasterization` (no --use-angle / no Graphite flag on the
  command line, so Chrome's defaults apply: ANGLE-on-Metal for GL, Skia GPU raster). `lsof` shows it has
  `/Library/GPUBundles/XeMTLDriver.bundle/.../XeMTLDriver` and `libvulkan_intel.dylib` mapped: Chrome's GPU
  process renders through our driver.
- The Chrome GPU process writes NO xemtl.log line (sandboxed: it cannot write $TMPDIR), so its driver
  settings cannot be read from logs.

## Step 1: earlier findings and the async upload

### text-glitch-20261215 (different bug, already fixed in the installed line)
- Stale/half-drawn text in WindowServer: XeMTL dropped `-[MTLTexture didModifyData]` for CA client-storage
  stand-ins, and the <=1 MiB stand-in pool copied client bytes once. Fixed by the didModifyData patch.
- Tests A (`no-pageoff`) and B (`asyncup-off`) were negative for THAT bug.
- That bug is in WindowServer's CA image path (CPU-drawn layer bytes). Chrome's web/UI content arrives as
  IOSurfaces rendered by Chrome's GPU process, a different path.

### 601ea68b async host-import surface-in (gpu-perf-20261216)
- `nvmtl_vk_image_write` / `nvmtlSurfaceIn` copy IOSurface pages into the driver's private image.
  601ea68b makes the host-import copy submit without a CPU wait (`nvmtl_asyncup_submit_cb`), keeps the
  in-flight handle in `img->up_token`, widens the post-copy barrier to ALL_COMMANDS.
- Knob, from the disassembly of 601ea68b (`_nvmtl_vk_image_write` @0x30346): read ONCE per process into the
  static `_nvmtl_async_surface_upload.on`:
  - env `XEMTL_ASYNC_SURFACE_UPLOAD` set: on iff it starts with `1`;
  - unset: ON in every process except WindowServer (`strcmp(getprogname(),"WindowServer")`).
  - So apps (Chrome's GPU process) have async surface upload ON by default, with or without the conf line.
    The conf line `=1` only adds WindowServer.
- The conf file is applied at driver load (`fopen("/Library/GPUBundles/xemtl/nvrm610.conf")`, each `XEMTL_*`
  line `setenv` unless already in the environment). So `=0` in the conf turns async off in every process that
  can read the file, at that process's next driver load: Chrome needs a relaunch, WindowServer a reboot.

### Can the async upload produce this stale rectangle?
- Ordering of an async copy is by queue order + barrier only. A consumer in the SAME process that is submitted
  after the copy sees the copy. A consumer in ANOTHER process (WindowServer compositing Chrome's IOSurface)
  is ordered only by the kernel's IOSurface implicit fence (XeGfx has `xg_surf_exec_lock`/`xg_surf_lock`,
  upstream patch 0021: per-IOSurface fence slots, 200 ms await timeout) and by the producer's own commit wait.
- Producer-side commit wait for apps is `XEMTL_SYNC_APP_SURFACE` (see step 2): apps wait at commit for
  command buffers that write IOSurfaces.
- A stale copy of a Chrome buffer looks exactly like the screenshot: Chrome redraws only the damaged rect into
  a recycled buffer and relies on the rest being intact; if a consumer copies/samples the buffer before the
  producer's write has landed (or keeps a copy at an old seed), the region shows the previous state.
  This is plausible but NOT proven for this screenshot.

## Step 2: which Chrome path is live

- Chrome 159.0.8154.112. `chrome://flags` (Local State `enabled_labs_experiments`):
  `enable-gpu-rasterization`, `enable-zero-copy`, `ignore-gpu-blocklist` (set 12-15 for the lag work).
- GPU process pid 719: `--type=gpu-process --enable-gpu-rasterization`, no `--use-angle`, no Graphite switch.
  Backend therefore = Chrome default on macOS (ANGLE Metal for GL contexts; Skia Ganesh-on-ANGLE or Graphite-on-
  Dawn-Metal depending on Chrome's field trial). Both are Metal and go through XeMTLDriver (lsof confirms it is
  mapped). Exact Skia backend is only visible in chrome://gpu ("Graphite" line) - user can read it there.
- Chrome's UI (omnibox popup is a separate views widget) is GPU-rastered into IOSurface-backed buffers by the GPU
  process, then handed to WindowServer as CALayer contents. With `enable-zero-copy`, CPU-rastered tiles are
  written straight into IOSurfaces and sampled by the GPU through `nvmtlSurfaceIn` (host-import copy = the path
  601ea68b made async).
- Sandbox check (Chrome's embedded .sb profiles, `strings` of Chrome Framework): `(allow file-read-metadata
  (subpath "/"))` in the common profile and `(allow file-read* (subpath "/Library/GPUBundles"))` in the GPU
  profile. So the GPU process CAN `access()` `/private/tmp/xemtl-sync-app-surf` (re-checked every 1 s in
  `nvmtlSubmitWithEvents` @0x77ff5: `syncOn = getenv("XEMTL_SYNC_APP_SURFACE")=="1" || access(flag)==0`)
  and CAN read nvrm610.conf. Hypothesis "sandbox hides the sync flag from Chrome" is therefore very likely
  FALSE (not tested inside the sandbox, but the rules allow it).

## Step 3: no-reboot A/B for the user (one test per Chrome launch)

Rules for every test:
- Quit Chrome completely first (Cmd-Q, check no "Google Chrome" in Activity Monitor), otherwise `open` just
  focuses the running copy and nothing changes.
- Knobs are passed with `open --env`. Chrome's helpers (incl. the GPU process) inherit the browser's
  environment, and in XeMTL the environment wins over nvrm610.conf. No sudo, no file edits, WindowServer
  untouched. To end a test: Cmd-Q and start Chrome normally.
- Test the same way each time: type ~20 letters slowly and fast in the URL box, arrow up/down in the list,
  for ~1 minute. Note "flicker yes/no".

| # | command (after Cmd-Q) | changes | if flicker STOPS |
|---|---|---|---|
| 0 | `open -a "Google Chrome"` | nothing (baseline) | - (confirms it reproduces) |
| 1 | `open -a "Google Chrome" --env XEMTL_ASYNC_SURFACE_UPLOAD=0` | XeMTL in Chrome's process: surface/texture uploads go back to synchronous (both the old staged async and 601ea68b host-import async). Apps had this ON by default even before 601ea68b. | bug is the driver's async upload path in the producer process -> source fix in `nvmtl_vk_image_write`/`nvmtlSurfaceIn` async bookkeeping |
| 2 | `open -a "Google Chrome" --env XEMTL_NO_FBCACHE=1` | XeMTL framebuffer cache off (render passes rebuilt each time) | stale framebuffer/attachment cache on partial redraw (Chrome redraws only the damage rect, LoadAction=Load) |
| 3 | `open -a "Google Chrome" --env XEMTL_NO_FASTFULLCLEAR=1` | render-pass fast full clear off | fast-clear state not resolved before the surface is shared |
| 4 | `open -a "Google Chrome" --env XEMTL_NO_SURFACE_CACHE=1` | IOSurface image "made per texture" instead of "shared per IOSurface" | two MTLTexture objects on one IOSurface share a cached image with a stale seed/content |
| 5 | `open -a "Google Chrome" --args --disable-features=SkiaGraphite` | Chrome uses Ganesh instead of Graphite (no-op if chrome://gpu already says Graphite disabled) | Graphite/Dawn usage pattern triggers it; then repeat 1-4 with Graphite to find the driver part |
| 6 | `open -a "Google Chrome" --args --disable-gpu-rasterization --disable-zero-copy` | CPU raster, copied (not zero-copy) into GPU tiles | raster/zero-copy IOSurface path (CPU-written IOSurface -> async surface-in) |
| 7 | `open -a "Google Chrome" --args --disable-gpu-compositing` | Chrome does no GPU drawing at all; WindowServer gets CPU-drawn IOSurfaces | it is on Chrome's GPU-producer side (any of 1-6); if it STILL flickers, the stale data is made in WindowServer (step below) |

Reading the matrix:
- 1-4 isolate a driver feature inside Chrome's process; 5-7 isolate Chrome's own rendering path.
- If only 7 helps (1-6 do not): the producer's GPU writes are not complete/visible when WindowServer samples the
  surface -> next measurement: `--env XEMTL_SYNC_APP_SURFACE=1` is already in effect via the flag, so try (value format not checked in the disassembly)
  `--env XEMTL_SCHEDULE_AFTER_SURFACE_WRITES=1` and capture `xegfx` implicit-fence stats (kernel patch 0021
  counters `xg_surf_sync_*`: waits / timeouts at 200 ms).
- If 7 does NOT help: the WindowServer side. That needs a reboot per test (WS reads its knobs once):
  `sudo sed -i '' 's/XEMTL_ASYNC_SURFACE_UPLOAD=1/XEMTL_ASYNC_SURFACE_UPLOAD=0/' /Library/GPUBundles/xemtl/nvrm610.conf`,
  reboot, retest (undo: the same sed with 0 and 1 swapped, reboot). NOTE: this conf line also turns async OFF
  in every app (the conf is setenv'd at driver load in all processes), so do test 1 first; the conf test
  then only adds WindowServer.

## Step 4: status

- No source evidence yet that pins one component, so NO patch is staged (root-cause rule: no guard).
- Proven: async surface upload is ON in Chrome's GPU process by default (not only via the conf); the conf
  and /private/tmp flags reach the sandboxed GPU process (rules allow it); 601ea68b is installed.
- Not proven: that the async upload is the cause. The screenshot shape (stale block aligned to the row's
  top-left, older state of a region Chrome did not re-damage) fits "a buffer missed an earlier write"
  (producer path) as well as "consumer kept/sampled an older copy".
- Exact next measurement: run tests 0, 1, 7 first (three Chrome relaunches, ~5 minutes). Report results;
  the matching row above says which code to open next.

## Step 5 (2026-12-19, second agent): root cause found in the 601ea68b disassembly

Source used for reading: `~/hackintosh/src/NvGfx-stab/plugin/{NVMTLObjects.m,NVMTLDevice.m,nvmtl_vk.c}` and
`~/hackintosh/src/XeMac/archive/graphics/source/plugin/nvmtl_vk.c` (same functions; layout confirmed against the
601ea68b disassembly, offsets below are 601ea68b file offsets = vmaddr).

### The cross-process contract that 601ea68b breaks
- Single-plane IOSurface textures live in the surface's **family VRAM**: ONE GPU buffer per IOSurface, shared by every
  process (`nvmtl_surface_image_create` -> `nvmtl_vk_surface_vram`, log line "live in the surface's family VRAM (one
  per surface, every process)"). WindowServer and Chrome's GPU process draw/sample the SAME memory.
- Who has the newest copy is published as an IOSurface property `NVMTLVramAt:p<plane>` = {magic, seed, gen}
  (`nvmtl_vram_tag_set`). Any process whose texture sees `tag.seed == IOSurfaceGetSeed()` SKIPS its own upload
  (`nvmtl_vram_tag_current`, nvmtlSurfaceIn @0x2f91c) and uses the family VRAM as-is. In WindowServer this is the
  normal path: census shows `surface-in` 150-480 per 2 s but `host-in` 0-1 (all others skipped by the tag).
- Contract: the tag may be published only when the family VRAM really HOLDS that seed's pixels (for every process,
  not just for later work on the publisher's own VkQueue).

### What 601ea68b does in -[XeMTLTexture nvmtlSurfaceIn] (0x2f7d0)
```
2fa76 IOSurfaceLock(surf, ReadOnly, &seed)
2fada nvmtl_surface_host_xfer(r, row, 1)   -> nvmtl_vk_image_xfer_host -> (601ea68b cave 0x132c00)
                                              nvmtl_asyncup_submit_cb: copy pages -> family VRAM SUBMITTED, not waited
                                              (handle parked in img->up_token, img+0x68)
2fb1a IOSurfaceUnlock
2fb29 r->_surfSeed = seed; r->_surfSynced = 1
2fb4f if (r->_vramOn /*+0x1c8*/) 2fb69 nvmtl_vram_tag_set(surf, plane, seed)   <-- published while the copy is in flight
```
- In c666a7c5 the same call waited (`nvmtl_vk_submit_wait_at` -> drmSyncobjWait) before 2fb1a, so the tag was
  always true when published. 601ea68b removed that wait (the gpu-perf goal) but kept the tag publication.
- The async staged path for apps (`nvmtl_vk_image_write` with `g_up_force_async`, on in every app by default) has
  the same order; 601ea68b made it the COMMON case by putting the host-import path (the one that is actually used:
  census `uploads == host-in`) on it, in every app by default and in WindowServer through the conf `=1`.
- Ordering that exists for the in-flight copy: queue order + the TRANSFER->ALL_COMMANDS barrier, i.e. only work
  submitted later on the publisher's OWN VkQueue (`g_queue`, one per process). Nothing orders it against another
  process: the copy is not marked pending with the accelerator (no `nvmtl_vk_surface_gpu_mark`/dirty mark), not
  in any kernel implicit fence, and the IOSurface lock was already dropped.

### How that yields the stale rectangle
- (a) Chrome's GPU process uploads a CPU-written surface (zero-copy raster tile / any CPU-drawn IOSurface) -> tag
  says "current at seed S" immediately -> WindowServer (or Chrome's other contexts) skips its upload and samples
  the family VRAM on its own GPU context before Chrome's copy has landed -> it composites the PREVIOUS pixels of
  that region. The next composite (copy landed) is right again -> a one-frame flicker, not every keystroke.
- (b) WindowServer uploads a client surface (seed moved without a tag, e.g. after a CPU lock) -> copy in flight on
  WS's context -> Chrome reuses the buffer, sees the tag current, draws only the damaged row (LoadAction=Load) into
  the family VRAM -> WS's older copy lands over part of it. Same picture: older pixels in a sub-rectangle.
- Both match the screenshot (older state of a region of a partially redrawn buffer, captured by screencapture,
  intermittent). Async ON in apps by default explains "other apps too".
- NOT proven by a reproduction yet (step 6).

### CORRECTION (same day, after running the harness): the family-VRAM path is OFF on this machine
- A fresh process on 601ea68b logs `item 7: IOSurface textures private per process (copies) (NVK import ABSENT ...)`
  and `surface N 1024x1024 pitch 4096 -> an image in the surface's own pages (no copies)`. So `_vramOn` is never set
  here (NVK stage import is absent on the Intel/ANV stack) and the tag race above CANNOT happen on this machine.
- Single-plane IOSurface textures with a 32-byte-aligned row are `_hostImg`: the Vulkan image IS the surface's pages
  (nvmtlSurfaceIn returns at once, no copy). Surface-in copies (the 601ea68b async path) happen only for multi-plane
  surfaces (video), odd pitches, or when the host import is refused ("not all writable memory").
- WindowServer census at the screenshot (22:36:08) and at the CoreAnimation "timed out fence" times (01:39-01:40):
  `host-in` 0-2 per 2 s against 400-3900 surface-ins. The async upload is essentially idle while the bug happens.
- Conclusion: the 601ea68b async upload is very unlikely to be the cause. The tag-order patch built for it
  (73a6ca13..., cave 0x132d00) is a no-op here and is NOT staged. The harness (vramrace) shows 0 stale reads in
  100 cross-process iterations on 601ea68b, consistent with this.

## Step 6: harness results (fresh processes, nothing installed)

Tools in `tools/` (sources also in `~/hackintosh/src/gpu-glitch/`). Build lines are in each file header.
Harness pitfall: with `GB_DRIVER=<file outside the bundle>` XeMTL cannot find `air-runtime/libLLVM.dylib` next to the
driver, so NEW shader sources fail ("translation produced nothing" / "function has no SPIR-V"); only sources already
in `/Library/GPUBundles/xemtl/aircache` work. vramrace/hostrace therefore reuse gpubench's exact shader text. rtest
runs on the installed driver (601ea68b, same bytes as the staged one).

| test | what it does | result on 601ea68b |
|---|---|---|
| `vramrace 100 4096` | uploader CPU-writes a global IOSurface, queues ~8 ms GPU work, samples it (surface-in), a 2nd process samples the same surface at once | 0 stale reads / 100. Texture is `_hostImg` (no copy) because family VRAM is absent |
| `hostrace 60 2048 0` / `... 1` | producer process (like Chrome) GPU-clears the surface after ~4 ms of compute, commit + waitUntilScheduled (+ optional encodeSignalEvent), consumer process (like WindowServer) samples it with a fresh texture | 0 stale / 60 in both modes. The app-side surface sync (`/private/tmp/xemtl-sync-app-surf` present) holds commit until the GPU write lands |
| `rtest` | round clip mechanisms: FragCoord, discard circle, analytic coverage + premultiplied blend (FragCoord and UV), stencil clip, alpha-to-coverage 4x, discard 4x, coverage 4x | ALL correct: corner white, centre blue, FragCoord gradient right |

## Step 7: status of both bugs (2026-12-19 ~02:10)

### Bug 1: stale rectangle in Chrome's omnibox dropdown
- NOT caused by the 601ea68b async upload (disproven for this machine: family VRAM is absent, single-plane surfaces
  are `_hostImg` with no copy; WindowServer did 0-2 host-in uploads per 2 s while the bug showed).
  `withdrawn-vramtag/patch_xemtl_vramtag_order.py` (tag published only after the copy) is a correct fix only for a
  stack WITH family VRAM. It is a no-op here. NOT staged.
- CoreAnimation "timed out fence" (WindowServer, com.apple.coreanimation:Render): 10 at 22:25, 62 at 22:28 (Chrome
  start), 2 at 22:39, 4 at 00:41, 7 at 01:39-01:40, 2 at 01:59 (01:59 = this agent's GPU-load harness). None at the
  22:36:08 screenshot. WindowServer host-in was 0 at 01:39-01:40. So the fence timeouts follow GPU load/latency
  (frames late), they are not proven to be the stale-rectangle mechanism.
- Cross-process path on this machine: Chrome's GPU process renders straight into the IOSurface's pages (`_hostImg`),
  WindowServer samples the same pages through its own host import. Correct order relies on the app-side commit sync
  in `-[XeMTLCommandBuffer(EventSubmission) nvmtlSubmitWithEvents]` (0x77f93..0x7822a): for a non-WindowServer
  process with `XEMTL_FLUSH_APP_SURFACE`/`XEMTL_SYNC_APP_SURFACE` on, it scans the buffer's XeMTLSubmissionParts:
  r15 = some part writes an IOSurface (part+0x2288 set non-empty), bl = some part has +0x2298 set; the sync/flush is
  applied only when r15 && !bl. A buffer whose part has +0x2298 set is EXEMPT. What +0x2298 means was not decoded
  (written at 0x72736/0x76a24 among others). hostrace with encodeSignalEvent did not hit the exemption.
- Open suspects, in order: (1) that exemption (if Chrome's buffers set +0x2298 they hand surfaces to CA before the
  GPU write lands; WindowServer then composites the damaged rect from pages not yet written = exactly the picture);
  (2) a Chrome-process rendering bug in partial redraw (LoadAction=Load into a recycled buffer) - would put the stale
  pixels INTO the surface, the earlier A/B row 2-4 tests isolate it; (3) WindowServer partial-damage composite reading
  a surface while Chrome's next write is in flight (buffer reuse).
- Next measurement (no reboot, no sudo): the previous agent's step 3 tests 0, 1 and 7 (one Chrome relaunch each).
  Test 1 (`--env XEMTL_ASYNC_SURFACE_UPLOAD=0`) is now expected NOT to help (async is idle on this path); if it does,
  this analysis is wrong. Test 7 (`--disable-gpu-compositing`) stopping it points at suspect 1/2/3 on the GPU side.
  Then decode part+0x2298 in nvmtlSubmitWithEvents (who sets it, 0x72736 / 0x76a24) and extend hostrace to set it.
  (`XEMTL_DEBUG_WAIT_EACH` was checked: in `-[XeMTLCommandBuffer commit]` it only drives "CB commit/done" tracing,
  not a wait. Do not use it as a sync test.)

### Bug 2: round clips drawn as squares (Facebook reaction icons, Chrome profile picker logo)
- Every basic mechanism Skia/CA use for a round clip works through XeMTL in a fresh process (rtest table above).
  So it is not a generic stencil / discard / coverage / alpha-to-coverage / MSAA-resolve / FragCoord defect.
- Both failing cases are IMAGES clipped to a circle. Chrome on macOS can hand such a quad to CoreAnimation as its own
  CALayer (IOSurface contents + cornerRadius/masksToBounds); then the round clip is done by WindowServer, not Chrome.
  `tools/calround` reproduces that case (4 layers: colour, IOSurface contents, clipped IOSurface sublayer,
  continuous corners) but this agent's process may not capture the screen. User test from Terminal (has
  screen-capture rights): `~/hackintosh/usb/gpu-glitch-20261218/tools/calround ~/Desktop/calround.png` then open the
  PNG: four blue CIRCLES = WindowServer is fine; squares = WindowServer's CA corner mask on XeMTL is broken.
- If calround shows circles: run Chrome with `--args --disable-gpu-rasterization` (CPU raster) and, separately,
  `--args --disable-features=SkiaGraphite`; whichever brings circles back names Chrome's GPU raster path (Ganesh or
  Graphite shader) as the failing one, and chrome://gpu then says which backend to capture.
- No fix staged for bug 2: the failing mechanism is not identified yet.

## Step 8 (2026-12-20): driver stack re-tested; no driver bug found; user steps

Stack tested (installed): XeMTLDriver 4079b75a, perf ANV e0de2130 (HiZ 1.0, fmtlist, linear Tile4 shadow), stock ICD.
New tool `tools/clipcmp` (source `tools/clipcmp.m`, ~4.5 s wall, a few dozen tiny passes; results in `measurements/clipcmp-{stock,perf}-20261220.txt`).
Per-pixel compare against a CPU reference, 640x640 target, private texture AND IOSurface texture (Chrome's linear path), bg white and
non-zero clear (0.2,0.4,0.6): round clip via stencil (S8, D32S8, D24S8), depth mask (D32S8, D24S8), analytic coverage+blend, discard,
4x MSAA coverage, alpha-to-coverage 4x, stencil 4x D32S8 with MultisampleResolve into the IOSurface; plus a "painter" test (10 LOAD passes
of scissored rects, one cb per pass with CPU writes into the IOSurface in between, and one cb for all passes, full/dropdown-tile/random
scissors) against a CPU model (the stale-tile case). Run on stock ICD and on the perf ICD (XEMTL_ICD_LIB): both 55/55 cases exact,
0 bad pixels, circle corners = background, centre = blue, non-zero clear colour exact. `hostrace 40 2048 {0,1}` (cross-process producer/consumer
IOSurface) on both ICDs: 0 stale. Note: `/private/tmp/xemtl-sync-app-surf` is no longer created since core15 (kernel IOSurface fence
replaces the app-side commit wait); hostrace is clean without it.
Conclusion: stencil/depth-stencil/MSAA-resolve/discard/coverage/non-zero clear/LOAD-partial are correct in the driver on both paths. The perf
ICD, fmtlist and HiZ changes are not the cause. Not proven: anything about Chrome's own command stream, or WindowServer's CA corner mask.

### User steps (not done by the agent)
1. WindowServer corner mask: `~/hackintosh/usb/gpu-glitch-20261218/tools/calround ~/Desktop/calround.png` from Terminal (screen-capture
   rights), open the PNG. Four blue circles = WindowServer fine. Squares (esp. IOSurface-content layers 2-4) = bug is WindowServer/CA on XeMTL.
2. Chrome A/B without the perf ICD: edit `/Library/GPUBundles/xemtl/icd-perf-apps` (sudo), put `#` in front of `com.google.Chrome`, Cmd-Q Chrome
   fully, start it, retest omnibox dropdown + Facebook reactions + profile picker for a few minutes. Restore the line afterwards.
   (Alternative without sudo: `open -a "Google Chrome" --env XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel.dylib` after Cmd-Q.)
   Squares/stale tile gone = perf ANV path in Chrome's actual command stream (then send chrome://gpu text and rerun with ANV_LINEAR_SHADOW=0
   via `--env ANV_LINEAR_SHADOW=0` on the perf ICD to see whether it is the Tile4 shadow). Still there = not the ICD.
3. Also compare `--args --disable-gpu-rasterization` and `--disable-features=SkiaGraphite` (see step 7) if calround shows circles.
