# extdisp-extend-20261215 (X3): HDMI as an extended desktop

**Status: rev 2 staged.**

Rev 1 (core 2edff6a7, display 00d7174a, accel 609ca54f) ran on hardware in the 12-15 18:29 boot:

**What worked**
- The core side is OK: `X3 extend ON pipe B HDMI-A-1 1920x1080@60 pitch 7680, 20 mode(s), EDID 256 B`, then the nub was published, and `X2 health … ok` held.

**What failed**
- XeGfxDisplay refused the KAPI: `X3: KAPI pointers not in kernel memory`.
  - Its check required addresses ≥ 0xffffff8000000000.
  - The core is in the Aux KC at 0xffffff7f9…, below that bound.
- So there was no second framebuffer.
- The monitor stayed black: pipe B scanned its empty placeholder.

**Rev 2 fixes**
- **display:** the check is now the panel framebuffer's own test (a canonical kernel-half address, 8-aligned). The KAPI's magic, version and size checks still apply.
- **core:** a 30 s watchdog after the extended commit. If no XeGfxExtFramebuffer has presented by then, pipe B falls back to the X1 mirror (log line `kms: X3 no extended framebuffer presented in 30 s: pipe B falls back to the X1 mirror -> 0`). The extended interface then answers NOT_READY, so a late adapter stays out.
- The accel (609ca54f) is unchanged.
Stage A is implemented: macOS should see two displays you can arrange. The external display is drawn by a CPU copy, not a zero-copy flip. Stage B (accelerated flips on pipe B) is designed below but not built.

Today, with core 5b1869b3 and `xegfx-disp-ext=1`, the HDMI output is a hardware mirror: macOS sees one display. X3 turns pipe B into a second, independent display. Everything is behind a new NVRAM gate, `xegfx-disp-extend`. Without it, all three kexts behave as the installed ones do.

| file | sha256 | what |
|---|---|---|
| `core/XeGfx.kext` | `c208c2504d28f6d201f69ec71f32cf4acf001f5589cf1036aa1256cc94341e06` (UUID 418903C9-5A3C-34C6-AF53-5E540A3C67F4) | core 5b1869b3 (X2) + `patches/07` (rev 2: mirror fallback) |
| `display/XeGfxDisplay.kext` | `904c628d9294df320f3eb69ec99839fee3c2c72ebe804fb13ece61ed1ca6ceb0` (0.6.0) | installed 0.5.1 PI1 aca207b0 + `patches/08` (rev 2: pointer check fixed) |
| `accel/XeGfxAccel.kext` | `609ca54f5d7d49e1292b6a98900c282b28ccc60f738a9cbeaeed9af094138029` (0.1.1) | installed 0.1 d035794a + `patches/09` |
| `install-extdisp-extend.sh` | SHA256SUMS | `status` / `core` / `display` / `accel` / `extend on\|off` / `restore` |
| `build-core.sh`, `build-display.sh`, `build-accel.sh`, `build-idrfix-x3.sh` | SHA256SUMS | reproducible builds: each runs the gate, then builds twice |

All three kexts load from `/Library/Extensions` through the Aux KC. OCBOOT has no XeGfx kexts (checked), so nothing goes into OpenCore.

## Reproducibility (all done here, no sudo)

**Gate: the unmodified sources rebuild the installed binaries exactly.**
- **Core:** core-idrfix + 03 + 05 + 06 → `5b1869b3`. It is also `5b1869b3` with `xg_i915_flip.c` recompiled, which X3 needs because of its pool size.
- **XeGfxDisplay:** `src/display-info` → `aca207b0`.
- **XeGfxAccel:** `kexts/NVRM/accel` (the same md5 in every NvGfx tree) + SDK 15.4 + ad-hoc `codesign` → `d035794a`. The installed file is the signed build output, `~/src/NvGfx-build` ecd7c415 before signing.

**Patched builds:**
- Each patched kext was built twice and gave the same sha both times.
- Undefined symbols are unchanged for the core and the accel.
- XeGfxDisplay gains only `IOFramebuffer::open/close`, from the vtable of the new class (IOGraphicsFamily KPI it already links).
- The warning count of the accel is unchanged (36). The display builds with no warnings.
- Versions:
  - XeGfxDisplay 0.6.0.
  - XeGfxAccel 0.1.1.
  - The core keeps 0.0.44, as every core bundle so far.

## Design

```
 HDMI-A-1 / DDI B ── pipe B ── plane 1 B ── PLANE_SURF_1_B ─► XeGfxExtFramebuffer scanout (KAPI, contiguous WC, GGTT slot 3)
 eDP        ──────── pipe A ── plane 1 A ── PLANE_SURF_1_A ─► WindowServer frames (accel zero-copy flips, unchanged)
```

### 1. Core (patch 07)

The patch touches `xg_display_hook.c/.h`, `xg_kext.cpp` and `xg_i915.h`.

**Gate**
- NVRAM `xegfx-disp-extend=1` (together with `xegfx-disp-ext=1`) → `compat.linuxkpi.i915_xegfx_extend=1`.
- `xegfx-disp-ext` is clamped to 0..2. A separate key was used instead of `ext=3` because the running core would read `ext=3` as `2`.
- An older core ignores the new key and keeps mirroring.

**X3 in `xg_kms_ext_setup`.** It uses the same connector discovery, X2 DSB-off prepare and X2 pipe A health check / rollback as X1. Then:
- It captures the connector's EDID modes: 23..61 Hz, progressive, ≤ 3840x2400, ≤ the dot clock limit, deduplicated, at most 32. The EDID's preferred mode is the first choice.
- It copies the raw EDID.
- It commits pipe B on its own placeholder framebuffer (its own shmem object, unscaled, pitch 256-aligned like the KAPI scanouts).
- The mirror stays off: `gXgExtOn` stays 0, so J1/X1 never writes PLANE_SURF_1_B and pipe A's commits never carry pipe B.
- If the extended setup fails, it falls back to the X1 mirror.

**New KAPI (`xegfx-kms-ext-kapi`, magic 'XGKX' v1, 136 B).** It is on a new `XeGfxExtDisplayNub` (fb-index 1), its own class, so the old XeGfxDisplay never binds it. Calls:
- `getInfo`, `getEdid`, `getMode(n)`.
- `setMode(n)`: a modeset of pipe B, with the X2 health check and a fallback to the previous mode.
- `present(handle, offset)`: PLANE_SURF_1_B → a KAPI scanout. It uses `trylock`, and costs one register read when nothing changed.
- `waitVblank`: pipe B.

**Re-present after commits.** Any i915 commit that touches pipe B's plane puts the placeholder back: a pipe B modeset, a DDB change from a pipe A commit, or a resume. So `xg_kms_update_joiner()`, which runs after every commit path (K3, A1, Tile4/CCS layout, colour), re-points PLANE_SURF_1_B. The adapter also re-presents about once a second.

**Scanout pool.** `XG_SCANOUT_GGTT_MAX` / `XG_KMS_SCANOUT_MAX` go from 2 to 3.
- **Proven from source:** the 2-slot pool is already full today, with the panel scanout plus the C1 hardware cursor (`xg_scanout_ggtt_map` in `xg_kms_cursor_enable`). The external scanout would have failed with ENOSPC.
- The S0ix PTE save/restore loop already covers every slot.

### 2. XeGfxDisplay 0.6.0 (patch 08)

The patch adds `XeGfxExtDisplay.{h,cpp}` and a personality. **`XeGfxDisplay.cpp/.h` are byte-identical** to 0.5.1.

`XeGfxExtFramebuffer : IOFramebuffer` is a new, small class (not a subclass of XeGfxFramebuffer), so it stays out of these: XeGfxFBClaim, the panel's M3d/S3 gates, AGDC's slot table, and the old accel's head-4 logic.
- **Modes:** from the core's EDID list, with real timings, the EDID size in mm, and the preferred mode as Default + Native.
- **EDID:** `getDDCBlock` + HLDDC sense, so IODisplay and System Settings see the real monitor.
- **Scanout:** one KAPI scanout, sized for the largest mode (≤ 40 MB, otherwise the current mode only).
  - Each mode is a view of it with pitch = align256(w*4).
  - The aperture is the whole allocation.
- **Pipe B:** PLANE_SURF_1_B is pointed at the scanout at start, at mode set, at power-on, and once a second.
- **Power:** the native IOGraphics power path, the same 3-state code as the panel.
- **vblank:** a timer at the mode's refresh rate.
- **Not built in:** no hardware cursor (WindowServer draws it), gamma ignored, no hotplug.
- **Controller:** its own `IOFBDependentID` (…0002). It has its own controller, workloop and power, and a 1 s modeset on it never holds the panel's workloop. No hardware mirroring is offered.
- **For the accel:** `xgGetScanoutInfo` (v2, head 5) describes the current mode's view.

### 3. XeGfxAccel 0.1.1 (patch 09)

- `kNvMaxFB` 5 → 6. The value reported to the family in `populateAccelConfig` stays 5.
- **Head 5:** `XeGfxExtFramebuffer` gets its own notifier and is slotted as head 5. It is never head 4 and never the primary framebuffer. Its gate is `XeGfxL0Ready`, published 3 s after its start.
- **Boot-arm sequence:** after "4/6 head 4 piped" and before "5/6 iop=1", it waits up to 15 s for head 5 when the core reports `XeGfxExtendLevel`. It lets a pipe the family is making land first, then registers head 5. If head 5 is not ready, it is left out and the panel boots as today.
- **Head 5 frames:** head 5 gets no framebuffer resource (CPU-only, like NMIntelFB). Its frames take the existing copy path, IOSurface → its scanout's kernel mapping.
- **Guards added so head 5 can never touch pipe A:**
  - no colour/LUT commit for head 5;
  - no wait on pipe A's frame counter;
  - the synchronous `nvAccelXeFlip` is restricted to head 4 (the K9 deferred flip already was);
  - `nvXeRestoreCopyTarget` only acts on XeGfxFramebuffer.
- **New sysctl:** `debug.xegfxaccel_iop_ok_h5` counts the frames copied to the external display.

### How each display gets its frames, and how accel binds framebuffers

**Binding**
- IOAccelDisplayMachine pipes are bound per IOFramebuffer by `found_framebuffer()`. `NVDisplayPipe::performTransaction` finds the head by the pipe's framebuffer (pipe+0x98 → `fFBs[]`).
- WindowServer composites each display into its own IOSurfaces and submits one transaction per pipe.

**Per-display drawables are not a XeMTLDriver problem**
- The plugin renders the IOSurfaces. Which display a frame goes to is decided only by the kernel pipe.
- The plugin draws a surface Tile4 only after the head-4 flip has flipped it (`gXeScanoutIds`), so head-5 surfaces stay linear.
- For page-off surfaces, `nvXePoBeforeScan` runs before the copy.
- So **no userland change is needed for stage A** (an inference from the source).

## Proven vs speculative

**Proven (offline):**
- All three gates, and two identical builds of each.
- Symbol and warning checks.
- The core binary contains the X1/X2/V2/M1/03/05 markers that `install-video-system.sh` checks.
- With the gate off, no new code path runs:
  - **core:** `xg_display_extend_level()` is 0, the mirror code is identical, and `xg_kms_ext_commit(…, NULL)` behaves as before. The only always-on change is one more slot in the GGTT pool, which nothing fills.
  - **display:** `XeGfxExtFramebuffer` only matches `XeGfxExtDisplayNub`, which only exists with the gate on.
  - **accel:** head 5 is never published, and the boot-arm block is skipped without `XeGfxExtendLevel`.
- The pool-full finding above.
- Your monitor: HDMI-A-1, 45 EDID modes, preferred 1920x1080@60 (17:36 boot log). X3 picks the same mode.

**Speculative, needs hardware testing:**
- That WindowServer accepts a second IOFramebuffer whose display pipe gets no framebuffer resource, as the old NMIntelFB copy path did, and lists it in System Settings → Displays with arrangement.
- That the copy path draws a correct picture:
  - Linear surfaces are expected for head 5.
  - If the image is scrambled, the surfaces are Tile4 and stage B is needed for a picture.
- Copy cost: about 3-8 ms per 1080p frame on WindowServer's display thread, with no vblank sync, so some tearing is possible. It may lower the panel's frame rate while the external display animates.
- That nothing else in CoreDisplay needs AGDC for display 2, because AGDC only enumerates XeGfxFramebuffer.
- Re-presenting after i915 commits and after S0ix resume. Until the keepalive fires, the external display can show black for up to 1 s.
- **Not handled:**
  - **Hotplug:** the monitor must be connected at boot. An unplug leaves a phantom display.
  - **Joiner:** a panel mode that needs the joiner (pipe B) fails while X3 holds pipe B. Native 1920x1200 never needs it.
  - **Type-C DP:** only with `ext=2`, untested.

## Stage B (not built): full accel on both displays, estimate 3-5 days plus hardware iterations

**Plan**
1. **Core:** a pipe-B `plane_layout2`, so plane B can scan Tile4 / Tile4+CCS. Return pipe B's frame counter (0x71040) to the accel.
2. **Accel:**
   - make the K9 deferred flip worker per head (head 5 writes PLANE_SURF_1_B = the frame's GGTT slot);
   - per-head flip slots, front/prev/uncertain sets and `gXeScanoutIds`, so the plugin draws head-5 surfaces Tile4;
   - a per-head plane layout and vblank wait;
   - per-pipe colour.
3. **Display:** `waitVblank` from the core instead of the timer.

**Risk:** medium-high. The flip worker and Tile4 bookkeeping are global today, and they are the most delicate code in the accel (flicker/fence history in the comments).

## X3q (XeGfxDisplay 0.6.6, patch 28): the panel drops out of macOS after an external unplug/replug

**Symptom (boot 12-16 01:12:32: core-x3p 38354209, display 0.6.5, accel 0.1.13, ext=2):**
- After a USB-C LG unplug/replug, the LG works but the internal panel's image is frozen.
- Displays settings and `system_profiler` list only the LG.

**Root cause (proven from the WindowServer + XeGfxDisplay log):**
1. The panel and the external framebuffer share one IOFBDependentID, so IOGraphics treats them as one controller. A connect change on either framebuffer is reprocessed on every framebuffer of that controller: `extProcessConnectionChange` -> `destroyDisplayConnects` + `processConnectChange`. So the panel's IODisplay is rebuilt on every external unplug and replug.
2. IOGraphicsLib then rebuilds the panel's mode list. It installs the panel's own unscaled timing under its arbitrary ID `0x80000000 + seed + array index`, where the seed steps 0x1000..0x7000 per rebuild.
3. WindowServer restores the panel to array index 0 of that rebuild:
   - 01:15:55 `Setting mode 0x80003000 ... displayID 0x6b8582e0` (the panel's ID; isBuiltIn=YES at boot);
   - 01:16:53 `0x80007000`;
   - also in the 00:53 boot, 00:55:49 `0x80003000`.
4. `XeGfxFramebuffer::setDetailedTimings` *keeps* that unscaled timing, but `s3Index()` only knows the driver's own mode IDs and the scaled IDs. So `setDisplayMode` logged `S3: setDisplayMode(2147495936, depth 0) refused (ready=1)` and WindowServer took the panel offline: `Setting main display ... offline`, the panel became `0x003f003c` isBuiltIn=NO, and main moved to the LG.
5. The X3p black panel from 00:55 was the same event. X3p's PLANE_SURF_1_A restore only brings back the last frame, which is why the panel now looks frozen.

What was checked and ruled out:
- The pipe B commit's effect on pipe A: no underrun, DDB unchanged, CDCLK 307200 is enough.
- The head-4 `initFramebufferResource` lines. They are the accel's normal answer to WindowServer re-setting the panel's mode, not a cause.

**Fix (patch 28, XeGfxDisplay panel framebuffer only, 0.6.6):**
- `setDetailedTimings` records the IOGraphicsLib IDs (0x8000xxxx) of the unscaled timings it keeps, together with the measured base mode each one matches (60 Hz base or a K3 refresh).
- `s3Index()` answers those IDs as that base mode, so `setDisplayMode`, `getTimingInfo` and `getInformation` accept them with 0 register writes.
- The scaled-desktop table grows from 64 to 128 entries. The second display's sizes raise the offered count from 88 to 108, and the old cap silently dropped 40 scaled desktops.
- Dropped scaled IDs are now logged with the reason (first 6 per call).
- New log line: `S3: X3q n unscaled timing ID(s) answered as their base mode: 0x8000x000`.
- The external framebuffer and the IOFB layout are unchanged. Same IOFBDependentID/index: a separate controller would need dependent index 0, which collides in the AGDC slot table and the accel head map.

**Build:** `bash build-display-x3q.sh`.
- The gate rebuilds the installed 0.5.1 aca207b0 from source.
- Then patch 08 (0.6.5) + 28, built twice: `display-x3q/XeGfxDisplay.kext` sha256 `7931f05e7ad09484016f8f4a8603433cb1b52c8894ce2cd01cffe38176df5b46`.
- Same imports as 0.6.5.

**Install (one change):** `sudo bash install-extdisp-extend.sh display-x3q`, then reboot. Keep core-x3p; it is harmless and still useful.

**Verify:**
1. Unplug the LG, then replug it. The panel must stay in Displays settings and in `system_profiler SPDisplaysDataType`, and keep updating.
2. `log show --last 10m --predicate 'eventMessage CONTAINS "X3q" OR eventMessage CONTAINS "refused"'` must show the X3q line and no `setDisplayMode(214...) refused`.

**Rollback:** `sudo bash install-extdisp-extend.sh display` (0.6.5), then reboot.

## Rotation (x3rotate) verdict

- The user reported "could not rotate". Neither boot (00:53, 01:12) logged any connect change that was not an X3k hot-plug, and no validate with rotate flags (`X3: validate ... flags 0x30/0x50/0x60`). So the request never produced a rotated mode list.
- In IOFramebuffer, `requestProbe(kIOFBSetTransform)` -> `setTransform` raises a controller-wide connect change. With 0.6.5 that connect change hits the X3q bug: the panel goes offline. Any rotation attempt before 0.6.6 was therefore confounded.
- **One last test, after 0.6.6 is installed:**
  1. Run `tools/x3rotate 90` and keep its stdout (`requested` or `FAILED (0x...)`).
  2. Then run `log show --last 2m --predicate 'senderImagePath CONTAINS "XeGfxDisplay" AND eventMessage CONTAINS "X3: validate"'`.
- **Decision rule:**
  - If x3rotate says `requested` and no validate line with a rotate flag appears, IOGraphicsLib/WindowServer does not apply transforms to this framebuffer. Rotation is then not possible on macOS 26 without WindowServer support, and should be documented as unsupported (the accel's rotated copy stays unused).
  - If `FAILED (0xe00002d5/0xe00002c2)`, IOFramebuffer refused the probe. Same conclusion.

## X8 (investigation only, nothing staged): why WindowServer burns about one core with three displays

**Data (boot 03:46:30; display 0.7.1, accel 0.1.17, LG 4K on head 6 with zero-copy flips):**
- `WindowServer_2026-12-16-035500….cpu_resource.diag`: 90 s of CPU in 144 s.
- Heaviest stack: `update_display_callback` -> `CGXUpdateDisplay` -> `CDDisplay::present_update` -> `CoreDisplay::Display::Present/Commit` (12/31). Inside it:
  - `DisplayPipe::RunGPUDisplayPipe` -> `DisplaySurfacePool::GetNextSurface` -> `MetalDevice::SurfaceColorFill` -> `DisplaySurface::GetMTLTexture` -> XeMTL `newTextureWithDescriptor:iosurface:` -> `nvmtlNewSurfaceTexture` -> `nvmtl_po_prepare` -> `nvmtl_vk_surface_host_import` -> ANV `i915_gem_create_userptr` ioctl.
  - So CoreDisplay keeps making *new* display surfaces, clearing them and importing them into the GPU (userptr pin of 8100 pages each).
- Kernel log: about **25 new 3840x2160x4 (33 MB) accel resources per second** on WindowServer's main thread (tid 0x41b). Each is logged twice, so 6640 lines in 2 min. That is about one per LG frame (head 6 at about 28 fps).
  - The DELL (2 in 2 min) and the panel hardly allocate.
  - From 03:53:00 on (video playing) the rate is about 1000 per 20 s. From 03:47 to 03:52 (static desktop) it is 0.
- The churn is **not new with zero-copy**. The X4 copy-path boot shows it too (02:26: 280/min, 02:28: 210/min), as does 03:36 under X5 (572/min). It scales with how often the 4K display updates.
- No display falls back to software compositing in this boot's stack (no CA::OGL::SWContext / CompositorSW frames). All three pipes run `RunGPUDisplayPipe`.
- GPU clock: see the X7 analysis. The GT is EDP/IccMax-limited (0x1381a8 bit 8), not idle.

**Reading:**
- CoreDisplay's display-surface pool does not get the LG's (and DELL's) surfaces back for reuse, so it allocates a fresh 4K surface for nearly every frame.
- Each one costs a Metal texture, an XeMTL host import (page-off prepare + userptr pin) and a colour fill, on WindowServer's display thread.
- The panel's pool reuses its surfaces, although head 4 completes its transactions the same way (`signalTransactionInterrupt`).

**Unproven hypotheses, to test next:**
1. A pool surface is considered free only when the IOAccel display pipe reports it no longer displayed. Something specific to the external heads keeps them "in use", for example the page-off device cache attached per surface (`debug.nvaccel_iop_xe_po`: attached 1688 / detached 1674), or the family's per-pipe surface bookkeeping for heads 5/6.
2. The pool rejects returned surfaces because an attribute differs, such as colour space or EDR state per frame on the external displays.

**Proposed next steps (no build staged, because the cause is not yet proven):**
- **Diagnostic accel build:** log, per external-head transaction, the IOSurface ID and use count (`IOSurface::getUseCount` equivalent) when it is submitted, completed and released, and count distinct surface IDs per second per head. If the IDs never repeat, the pool is discarding them; then check whether use counts stay > 0 after completion.
- **XeMTLDriver (its own tree):** cache the host import per IOSurface ID, so that even a churning pool does not pin 8100 pages for every new 4K texture. Also look at `nvmtl_po_prepare` for new display surfaces: they are cleared by a GPU colour fill and need no page-off.
- **Minor:** the accel logs 7 lines per new resource (`newResource`/`newVidMemory`/`allocPhysical`/`resource init …`), about 350 kernel log lines per second during 4K video. Rate-limit them.

**X8 diagnostic build (accel 0.1.19, patch 41 on 0.1.18), staged:**
- Per head (4 = panel, 5 = DELL/pipe B, 6 = LG/pipe C), at most one log line per second:
  `X8: head N: F frame(s)/T ms, K on a new surface ID; use count at submit a..b, after our release c..d (n released); max retain r`.
  - "new surface ID" = not among the last 16 seen on that head. A pool that reuses its surfaces shows about 0.
  - Use counts come from `IOSurface::get_use_count()`, the count IOSurfaceIsInUse reads. They are read at performTransaction and when our external-head worker drops its reference after completing the frame.
  - Boot-arg `xegfxx8diag=0` turns it off.
- The seven per-resource lines (`newResource`/`newSysMemory`/`newVidMemory`/`newMemoryMap`/`resource init BEGIN/END`/`allocPhysical … REAL VRAM`) are rate-limited: the first 64 of each, then every 1024th, with a running count.
- One new import, `IOSurface::get_use_count() const`. `kmutil libraries` resolves it in com.apple.iokit.IOSurface 393.5.11, which the kext already lists in OSBundleLibraries. The build script allows exactly that symbol.
- The gates rebuild 0.1.12 … 0.1.18 (8edf0ec1). Built twice identically: `accel-x8/XeGfxAccel.kext` sha256 `93a76e11706e44f9fb00804ed3cd6ca1b4c0fdc5a8fc310b679d81361e7d7895`. Warnings 41 = 41.
- Install: `sudo bash install-extdisp-extend.sh accel-x8`, then reboot. Rollback: `accel-x7b`.
- Test: play a 4K video on the LG for about 30 s, then run `log show --last 1m --predicate 'eventMessage CONTAINS "X8:"'`.
  - If head 6 shows "on a new surface ID" close to its frame count while head 4 shows about 0, the pool churn is confirmed.
  - If the use count after our release stays >= 1 on head 6 but drops to 0 on head 4, something (the family's per-pipe bookkeeping, or a missing release on our side) keeps the external surfaces "in use". That is the fix target.
- **XeMTL:** source is local (`~/hackintosh/src/XeMac/archive/graphics/source/plugin/nvmtl_vk.c`). `nvmtl_vk_surface_host_get` already caches imports per IOSurface ID and size (`g_hc`, hit/miss counters). New surfaces are always misses, so caching cannot fix the churn; the pool's reuse is the fix point. No binary patch is needed.

## X9 (accel 0.1.21, patch 43, built, not tested on hardware): the external heads stop waiting for the latch after every flip

**Hardware 04:22 (0.1.20):**
- LG churn gone (X8 head 6: 40-43 frames/s, 0 new surfaces), but still about 40 fps on 60 fps video. WindowServer 63 %, GPU 60 %.
- WindowServer_2026-12-16-041951 covers 04:17-04:19, the boot *before* 0.1.20. It still shows the old churn path (GetNextSurface -> SurfaceColorFill -> XeMTL host import), which 0.1.20 removed on the LG.
- At 04:25 (no video) WindowServer was at 6.7 %. The DELL still gets a new surface per frame at 1-9 frames/s (cheap at 1080p, cause not found).

**Why about 40 fps:**
- The worker did, per frame: wait for the composite, map the slot, arm, then **sleep until PLANE_SURFLIVE showed the frame** (up to one refresh), and only then take the next frame. In the X3 stats the work time was about 16 ms per frame.
- Whenever composite + map + latch crossed a vblank, the next frame missed one: 60 -> 30-40 fps.

**Fix:**
- After the arming write (transaction already completed, X7/X8b), the worker returns at once and remembers the armed frame.
- The next frame waits for that one to be live only just before it remaps the other slot. By then it usually is (wait about 0).
- So one frame is armed while the next is prepared, with the same two slots per head. No core change.
- If the previous frame is not live within 60 ms: back to the copy path for that frame, as before.
- The X3 stats show `X9 pre-map wait last/max us (n waited)` per head.
- Boot-arg `xegfxx3pipe2=0` restores the X7 behaviour.

**Build:** the gates rebuild 0.1.12 … 0.1.20 (2f2295b0). Built twice identically: `accel-x9/XeGfxAccel.kext` sha256 `4a61b4797a5df4e048d8e450426646ce7f1ba9f78f020e2ef82afbd63f9ca400`. Warnings 41 = 41, imports as 0.1.19.

**Install:** `sudo bash install-extdisp-extend.sh accel-x9`, then reboot. Rollback: `accel-x8b`.

**Verify:** during 4K60 video on the LG, `sysctl debug.xegfxaccel_x3` head 6 fps near 60, pre-map wait mostly small.

**If it stays about 40:**
- The composite itself is the limit: GPU EDP clamp, GT 550-1700 MHz.
- Measure with the X8 line (frames/s submitted by WindowServer). If WindowServer submits only about 40/s, the limit is upstream of the accel.

**X8 results (accel 0.1.19, boot 04:14) and X8b (accel 0.1.20, patch 42), staged:**
- Churn happens on whichever external head is the one whose frame surfaces are still "in use" (use count 1) when our worker finishes with them:
  - 04:15 head 5 (DELL): every frame on a new surface, use count after release 1..1.
  - 04:16:55 head 6 (LG): 23/23 new, 1..1.
  - 04:15:50-56 head 6: 0 new, 0..1.
  - The panel (head 4) never churns.
- Nothing in the accel increments use counts (grep: no increment_use_count). The count belongs to the IOAccel family's in-flight transaction.
- Likely mechanism: `NVDisplayPipe::isTransactionComplete(txn)` ignored *which* transaction the family asked about. For heads 5/6 it answered "the worker is idle or only waiting for a latch". When our signal for frame N was handled while the worker was already busy with N+1, the family heard "not complete" and kept N, and its surface "in use", until a later signal. WindowServer's pool then had no free surface and allocated a new one.
- **X8b fix:**
  - Every external-head frame carries its transaction. When we complete it (at arming, at the end of the worker, or when a newer frame replaces it), it goes into a per-head ring of the 16 newest completed transactions.
  - `isTransactionComplete(txn)` answers true for those.
  - A resubmitted transaction is removed from the ring.
  - Boot-arg `xegfxx8txn=0` restores the old answer.
- The gates rebuild 0.1.12 … 0.1.19 (93a76e11). Built twice identically: `accel-x8b/XeGfxAccel.kext` sha256 `2f2295b0bae93fddb51249beccaba522af2cd359433cb7df59fe31d40eabdc90`. Warnings 41 = 41, imports as 0.1.19.
- Install: `sudo bash install-extdisp-extend.sh accel-x8b`, then reboot. Rollback: `accel-x8`.
- Verify: the X8 lines show heads 5/6 with "0 on a new surface ID" and "after our release 0..1" while video plays or windows move.
- **LG at about 38 fps:** the X5/X7 flip costs about 9-13 ms of latch wait per frame, but WindowServer already composes the next frame meanwhile (X7). The remaining limit is most likely the GPU: GT0 76-90 % busy at the EDP/IccMax-clamped 1250-1700 MHz, and 4K composition is about 4x the DELL's pixels. Two frames in flight per head would need a third flip slot per head and a re-arm-before-latch scheme. Not built; first see whether X8b's prompt retirement raises the rate.

## X7b (built, not tested on hardware): rotation actually rotates; Displays keeps the rotated display

**Hardware 12-16 03:46 (display 0.7.1, accel 0.1.17):**
- Rotation appeared for the DELL and the LG. The user picked 90 degrees on the DELL at 03:48:40.
- The log shows `validate 1920x1080 scaled 1080x1920 flags 0x30 -> OK`, 3 rotated timings kept, `X3: rotation 0x0 -> 0x30 (mode id 0x80003000)`, `IOFBTransform` = `XeGfxExtRotation` = 48, and the WindowServer layout with DELL [1080 x 1920].
- But the picture stayed unrotated, and the DELL's Displays pane lost control.
- `debug.xegfxaccel_x3`: head 5 frames were queued (about 1 per second while static) but neither flipped nor copied, and "last flip" never changed. The frames were dropped by a silent early return in the copy worker.

**Causes:**
1. **Accel:** X3r expected the *logical* frame (1080x1920) when the transform is 90 degrees and returned silently for anything else. The frames that arrived did not fit that check; most likely WindowServer, with IOFBTransform selected, hands over frames already rotated to the plane's 1920x1080 (unproven: 0.1.17 logged nothing).
2. **Display:** the rotation request selects IOFBTransform and raises a connect change. IOGraphicsLib then lists the transformed modes, and WindowServer restores the display to the driver's *current* mode first. That was still the unrotated base mode 0x1, hence `IOFBSetDisplayModeAndDepth: Failed to obtain mode info from IOFBGetDisplayModeInformation()` on the DELL at 03:48:40.545, after which System Settings no longer managed the display.

**Fixes:**
- **Accel 0.1.18 (patch 40 on 0.1.17):**
  - A 90/270 frame of the plane's own size is shown as it is (WindowServer rotated it), and may use zero-copy. Log: `X7b: head N: WindowServer rotates the frames itself …`.
  - A logical (axis-swapped) frame is still transposed.
  - 180 degrees follows what the 90/270 frames showed.
  - Anything that fits neither way is logged (`X7b: head N frame WxH fits neither …`) instead of being dropped silently.
  - The gates rebuild 0.1.12 … 0.1.17 (59684fa3). Built twice identically: `accel-x7b/XeGfxAccel.kext` sha256 `8edf0ec11de84d64d358032a3d8c4332f813d94521ee4e5fb6ada2e853c4608f`. Warnings 41 = 41, imports unchanged.
- **Display 0.7.2 (patch 39 on 0.7.1):**
  - `getCurrentDisplayMode` reports the variant of the current base mode that matches the selected `IOFBTransform`: the rotated detailed timing from setDetailedTimings, or the base mode for 0.
  - So WindowServer's restore after a rotation (or after rotating back) finds the mode in IOGraphicsLib's list.
  - Built twice identically: `display-x7b/XeGfxDisplay.kext` sha256 `148625e71a855fd4935c0bbe8e42f8457bf7b8bac713a1bc4f2e54b4861c7f50`. Imports unchanged.

**Install (one per boot):**
1. `sudo bash install-extdisp-extend.sh accel-x7b`, then reboot.
2. `sudo bash install-extdisp-extend.sh display-x7b`, then reboot.

Rotate the DELL back to Standard first if it is still at 90 degrees.

**Verify:**
- Rotate the DELL to 90. The log shows either `X7b: head 5: WindowServer rotates the frames itself` (frames flip zero-copy) or `X3: … rotated` copies (`debug.xegfxaccel_x3` copies rising).
- The picture turns, and the Displays pane keeps working.
- No `Failed to obtain mode info` line for the DELL's framebuffer.
- Rotate back to Standard.

**Rollback:** `accel-x7`, `display-x7`.

**If the picture is still wrong:** the `X7b: … fits neither` lines give the frame size WindowServer really sends.

## X7 (built, not tested on hardware): GPU "lag" findings, pipelined external flips, and the Rotation menu

### GPU lag (boot 03:21, three displays)

**The GT is not throttled (measured):**
- 60 samples of `debug.xegfx_gt_act` at 100 ms, at about 03:50: 17 in RC6 (0 MHz), 21 at 1800, 4 at 1750, 2 at 1900-1950, and 16 between 350 and 1700.
- The low readings are RC6 entry/exit ramps. Awake, the GT runs at the 1800 MHz floor (req 1800, max 2250).
- GS1 at the same time: util 65 % (RC6 moving), PP1 2.5 W, "last awake 1600".
- The "act 300 while 77 % busy" readings are sampling artefacts. The CPU limit flags (ICCMAX/PL4/MAX_TURBO) are IA-core limits.
- accel 0.1.17 adds `X7 GT limit 0x1381a8 … now: … logged: …` (GT0_PERF_LIMIT_REASONS: PROCHOT/THERMAL/RATL/VR_THERMALERT/VR_TDC/PL4/PL1/PL2) to `sysctl debug.xegfxaccel_gpu_sensors_status`, so a real GT clamp shows directly.

**Page-off is not the cost:** `debug.nvaccel_iop_xe_po` shows 1728 page-offs in total (avg 2.1 ms), only 22 of them for scan-out. The external frames are already in system memory.

**Where the time goes:**
1. The X5 flip completed WindowServer's transaction only after PLANE_SURFLIVE latched (head 6: 13 ms last, 17.8 ms max, 45 fps). WindowServer could not compose the next 4K frame meanwhile.
2. `S0ixStandbyApp` (com.labrouss.S0ixStandbyApp 0.10.4, /Applications) used **96 % of a CPU core** at the time. WindowServer was at 63 %, Chrome's GPU helper at 22 %. This is not a display-driver issue, but it eats the package power budget. Check or quit it.

**Fix in accel 0.1.17 (patch 37 on 0.1.16):**
- The external head now completes the transaction at the arming write, as the panel's K9 flip already does (its `armed` callback).
- The worker still waits for the latch before it maps the next frame into the other slot: one frame in flight per head.
- `isTransactionComplete` treats a head that is only waiting for its latch as complete, so WindowServer submits the next frame during the vblank wait.
- Boot-arg `xegfxx3latchwait=1` restores the X5 behaviour.
- The gates rebuild 0.1.12 … 0.1.16 (f3398973). Built twice identically: `accel-x7/XeGfxAccel.kext` sha256 `59684fa34c9b78550e6f4428e21be7ce057fa07861d6dde2510e7ac781758305`. Warnings 41 = 41, imports unchanged.
- Install: `sudo bash install-extdisp-extend.sh accel-x7`, then reboot. Rollback: `accel-x6`.
- Verify: `sysctl debug.xegfxaccel_x3` shows head 6 fps near the refresh rate while content moves.

### Rotation menu for the external displays (XeGfxDisplay 0.7.1, patch 38 on 0.7.0)

**Root cause (read-only reverse engineering of macOS 26.7.3 CoreDisplay in the dyld cache, `dyld_info -disassemble`):**
- `_CGXSetDisplayRotation` (the System Settings / displayplacer path) works as follows:
  1. It gets the framebuffer service.
  2. When the display is accelerated, it reads the registry property at CFString 0x7FF840530AF8 = "IOFBProbeOptions" (16 chars), as SInt32.
  3. It requires bit 0x400 (`testb $0x4, -0x3b(%rbp)`). Otherwise it returns 0x3f2 without doing anything.
  4. Only then does it map 90/180/270 -> 0x30/0x60/0x50 and call `IOServiceRequestProbe(fb, 0x400 | transform << 16)`.
- 0x400 is `kIOFBSetTransform` (IOGraphicsTypesPrivate.h). IONDRVFramebuffer publishes `IOFBProbeOptions |= kIOFBSetTransform` whenever its scaler info has kScaleCanRotate. XeGfxExtFramebuffer published the scaler info but never that property.

**Fix:** XeGfxExtFramebuffer publishes `IOFBProbeOptions = 0x400` with its scaler caps. The rest was already in place:
- IOFramebuffer's transform -> connect change -> IOGraphicsLib's rotated timings;
- X3r validation of axis-swapped rasters;
- the accel's rotated copy. The X5 zero-copy path falls back to the copy for rotated modes.

**Build:** `build-display-x7.sh`. The gate rebuilds aca207b0; 08 + 28 + 30 + 38, built twice identically: `display-x7/XeGfxDisplay.kext` sha256 `6503250e47f8f542e68d1ff722c2f9fd1807d2e8b6cae88d010b6e8135e3afe8`. Imports unchanged.

**Install:** `sudo bash install-extdisp-extend.sh display-x7`, then reboot. Rollback: `display-x4`.

**Verify:**
- `ioreg -c XeGfxExtFramebuffer -l | grep IOFBProbeOptions` shows 1024.
- System Settings > Displays > DELL/LG offers Rotation.
- Choosing 90°: the log shows `X3: validate … flags 0x30 -> OK` and `X3: rotation 0x0 -> 0x30`, and `debug.xegfxaccel_x3` reports `last rotated` with copies rising.

**Risks:**
- A rotated 4K frame is a CPU transpose (33 MB), so expect a lower frame rate on the rotated LG.
- If the Settings popup still does not appear, another check exists in the System Settings extension. `CGXSetDisplayRotation` itself is satisfied.

## X6b (core b46429e3): panic fix -- use instead of core-x6

**Panic 12-16 02:51 (OCXE, core-x6 b8d75e35 + accel 0.1.14):** `thread_invoke: preemption_level 1, possible cause: blocking while holding a spinlock`.

Backtrace: `nvAccelXeFlipDeferQueue` (from `NMXDisplayPipe::performTransaction` <- `IOAccelDisplayPipe::event_interrupt_gated`) -> XeGfxResident `xgFlipSnapshot` -> `xg_i915_flip_snapshot` -> `i915_active_fence_get` -> `linux_rcu_read_lock` -> `__lkpi_current` -> `linux_alloc_current` -> malloc (blocked).

**Root cause (proven from the backtrace and the source):**
- `xg_i915_flip_snapshot` (the K9 §32.14 snapshot in `xg_i915_exec.c`) takes `timelines->lock` (a spin mutex, preemption off).
- It then takes `rcu_read_lock()`. LinuxKPI's RCU reads `current`, which allocates the thread's task_struct the first time a thread enters LinuxKPI.
- When `performTransaction` ran on the IOAccel family's workloop thread (`event_interrupt_gated`, woken by the external heads' `signalTransactionInterrupt` since X3i/accel 0.1.10), that thread had never entered LinuxKPI, so the allocation blocked under the spinlock.

**Not an X5/X6 regression:**
- None of patches 22-35 touch `xg_i915_exec.c`.
- core-x6 = core-x5 in this function, and so is every earlier core including 0fa8f707 / 38354209. The 12-16 02:41 core-x5 boot simply did not hit it.
- So `core-x6-back` (core-x5) is not a fix; it only avoids nothing.

**Fix (patch 36):**
- `xg_i915_flip_snapshot` evaluates `current` before taking the spinlock, so the task_struct is made where the thread may block (thread context, family gate or WindowServer thread). It returns NULL if there is none; the accelerator then waits for idle as before.
- Disassembly order is now `__lkpi_current` -> kmalloc -> `__mtx_lock_flags` -> `linux_rcu_read_lock`.
- The build compiles `xg_i915_exec.c` from source (`build-idrfix-x6b.sh`, which it previously linked prebuilt). Proof that this is safe: the same build *without* patch 36 reproduces core-x6 b8d75e35 bit for bit.
- Build: `build-core-x6b.sh`. Gates 5b1869b3 / c208c250 / c208c250; core-x6 + 36, built twice identically: sha256 `b46429e3e5eb97328129393120aad692ca201b7228929eb9f5fa8eed2cf7385f` (UUID 86FE72B0).

**Install (from the HP profile, which shares /Library/Extensions + the Aux KC):** `sudo bash install-extdisp-extend.sh core-x6b`, then reboot.

**Rollback:** `core-x6b-back` (core-x5; has the same latent bug).

**Possible interim mitigation (unproven):** boot-arg `xegfxx3sync=1`. The external heads then complete synchronously, so the family workloop thread is not woken by the copy worker.

## X6 (built, not tested on hardware): cold hotplug -- no external display needed at boot

**Symptom (boot 02:41:08, core-x5, accel 0.1.14, display 0.7.0, ext=3, hotplug=1):**
- The machine booted with no monitor, then the DELL (HDMI) and the LG (USB-C) were plugged in after login. Both showed "no signal".
- The log has only `X1 no external display mirrored (none connected at boot …)`. X3 never came up, so no nub, no framebuffer and no hotplug poll existed.

**Core b8d75e35 (patch 34, merged tree: 22-25, 27, 29, 32, 34, fastclose 20 last):**
- When the extended desktop is on (`xegfx-disp-extend=1`, ext >= 1) and no external display was set up at boot, pipe B starts *idle*, as pipe C already does at ext=3:
  - no connector, link 0;
  - stand-in 4K/1080p modes;
  - an uncommitted 4K placeholder.
- Then:
  - X3 is on, and both nubs are published (pipe C too at ext=3).
  - The hotplug poll is armed even without `xegfx-disp-hotplug`.
  - The poll scans every external connector the setup saw. The first live one gets the full runtime setup: EDID, modes, X2 prepare, commit with audio, health check, ELD, and `connected 1` to the framebuffer, which raises IOFramebuffer's connect change.
- Unplug works as before. Log: `kms: X6 cold hotplug: …`.
- The 30 s X3 watchdog is not armed in this case, because there is no boot display to fall back to the mirror from.
- Not cold if a boot commit failed the pipe A health check (one try per boot, as before).
- Gates 5b1869b3 / c208c250 / c208c250 pass. Built twice identically: `core-x6/XeGfx.kext` sha256 `b8d75e354aa2f732ced380b5cee55b1c0daf66455342ce7e20a01889dd8851c8` (UUID E0361801).

**XeGfxDisplay 0.7.0:** unchanged. Every XeGfxExtFramebuffer already starts offline when the core says `connected 0` (X4), and comes online through its 1 s link check.

**Accel 0.1.16 (patch 35 on 0.1.15):**
- The boot arm already registers heads 5/6 once their framebuffers are ready, which an offline framebuffer is.
- Safety net: if the family made no display pipe for an offline head, the first mode change after it comes online registers it (the `debug.xegfxaccelfb=3` step), from a thread call 1 s later. Log: `X6: … late registration`.
- The gates rebuild 0.1.12 … 0.1.15 (35e47bea). Built twice identically: `accel-x6/XeGfxAccel.kext` sha256 `f3398973b95863dc4cd2513bd46d27cd22d5feb67521476e123bcc372c8510e7`. Warnings 41 = 41, imports unchanged.

**Install (one per boot):**
1. `sudo bash install-extdisp-extend.sh core-x6`, then reboot.
2. `sudo bash install-extdisp-extend.sh accel-x6`, then reboot. It accepts 0.1.14 or 0.1.15 as the current accel, so it can replace accel-x5.

**Verify:**
1. Cold boot with no monitor. The log shows `X6 cold hotplug` and `X4 pipe C idle`. XeGfxDisplay logs `X3: fb-index 1 … offline at start` and `X3/2: … offline`. `sysctl debug.nvaccel_heads_piped` includes 0x60, or `X6: … late registration` appears later.
2. Plug the DELL: `X3k HDMI-A-1 replugged … pipe B`, and the DELL lights.
3. Plug the LG: `… pipe C`, and the LG lights.
4. Unplug and replug each in turn.

**Rollback:** `accel-x5` (or `accel-x4`), reboot, then `core-x6-back` (core-x5).

**Risks:**
- A display pipe for a framebuffer that was offline at boot is the unproven part. The accel's late registration covers it.
- If WindowServer still does not composite the new display, a logout/login is the fallback (as documented for late heads).

## X5 (built, not tested on hardware): zero-copy flips for the external displays

**Problem (boot 02:24:24, X4 working):** the 4K LG on head 6 lagged. `debug.xegfxaccel_x3` showed work last 35955 us / max 111858 us and copy last 27510 us. Every 3840x2160 frame (33 MB) was copied by the CPU on the worker, after the page-off, which tops out at about 20-30 fps.

**Fix:** the external heads now flip the way the panel does (K9 zero-copy), and copy only when they cannot.

**Accel 0.1.15 (patch 33 on 0.1.14):**
- **Conditions for a flip:** no rotation, the frame size equals the plane size, its pitch equals PLANE_STRIDE, the plane is linear and the frame is not tiled.
- **Flip sequence:**
  1. The worker waits for the composite and the page-off, as before.
  2. It puts the IOSurface's system pages into a core GGTT flip slot: slots 3-4 for head 5 (pipe B), 5-6 for head 6 (pipe C); the panel keeps 0-2.
  3. It tells the core (`xgX3Flip`).
  4. It writes PLANE_SURF_1_B/C.
  5. It waits until PLANE_SURFLIVE shows the frame (<= one refresh, sleeping) before the transaction completes.
- The two newest surfaces stay retained.
- **Fallback:** on rotation, a geometry mismatch, a refused map or no latch in 60 ms, it copies as before. The core puts the adapter's scanout back on the plane first.
- **Stats:** `sysctl debug.xegfxaccel_x3` now ends with, per head: fps, flips (last/max us), copies (last/max us), refused, latch misses, and the last reason.
- **Log lines:** `X5: head 6 zero-copy ON …` / `zero-copy off (<reason>)`.
- **Boot-arg `xegfxx3copy=1`:** copy path only (A/B).
- The panel's slot count is clamped to 3, so it never uses the external heads' slots.
- **Build:** `build-accel-x5.sh`. The gates rebuild 99923fcc, cab4c4f4 (0.1.13) and 4935e2c9 (0.1.14). Built twice identically: `accel-x5/XeGfxAccel.kext` sha256 `35e47bea3b1adad287c6492b281a3e09d02819da443335db571a4c7d64bca1f0`. Warnings 41 = 41, imports unchanged.

**Core a843a74c (patch 32, merged tree: 22-25, 27, 29, 32, fastclose 20 last):**
- `xg_flip_init` can grow the slot set (it used to return the existing three). It also refuses a larger slot size instead of re-inserting live GGTT nodes.
- New `xgX3Flip(pipe, ggtt)`: the instance remembers the accel's frame.
  - The adapter's 1 s keepalive present and the post-commit reapply keep that frame instead of putting the stale scanout back.
  - `ggtt` 0, or any commit of that pipe, ends it.
- Gates 5b1869b3 / c208c250 / c208c250 pass. Built twice identically: `core-x5/XeGfx.kext` sha256 `a843a74cf9fa568a279d49f43ebadf539feccc775b2885af56ca439da3c0b3a3` (UUID 93726F89).

**Not done:**
- GPU blit and damage-rect/multithreaded copies were not built. With zero-copy the copy path only runs for rotated frames or mismatched modes.
- The page-off stays, because the plane scans the surface's system pages (as for the panel).

**Install (one per boot, on top of X4):**
1. `sudo bash install-extdisp-extend.sh core-x5`, then reboot. Nothing changes yet.
2. `sudo bash install-extdisp-extend.sh accel-x5`, then reboot. It refuses without core-x5.

**Verify:**
- `log show --last 5m --predicate 'eventMessage CONTAINS "X5:"'` shows `head 5 zero-copy ON` and `head 6 zero-copy ON`.
- `sysctl debug.xegfxaccel_x3`: head 6 near the refresh rate when content moves, copies about 0, flip last of a few ms.
- Then hot-plug each monitor and change a resolution. The log shows `zero-copy off (pitch != plane stride)` or a fallback while the geometry does not fit, then back ON.

**Rollback:**
- `accel-x4` (0.1.14), reboot, then `core-x5-back` (core-x4). core-x5-back refuses while 0.1.15 is installed.
- Quick A/B without reinstalling: boot-arg `xegfxx3copy=1`.

**Risks:**
- Unproven on hardware: WindowServer may reuse a surface while it is still the front.
- The panel already relies on the same contract (completion after latch). If tearing or stale frames show, use `xegfxx3copy=1`.

## X4 (step 4, hardware OK 12-16 02:24): panel + USB-C + HDMI = three displays

**Gate:** NVRAM `xegfx-disp-ext=3` together with `xegfx-disp-extend=1`. At ext=1/2 the new core runs the same paths as core-x3p (one extended display on pipe B).

**Core c06d7fce (patch 29, merged tree: 22, 23, 24, 25, 27 X3p, 29, then fastclose 20 last):**
- **Two X3 instances** (`gXgX3Inst[2]`): instance 0 on pipe B, instance 1 on pipe C.
  - Each has its own connector, placeholder, modes, EDID, presented surface, hotplug state and hardware ELD byte count.
  - The old X3 names are now fields of the current instance. That instance is only switched with `gXgKmsModeLock` held (KAPI calls through `ctx`, the hotplug loop, the boot setup). It is instance 0 again before the lock is dropped, so ext=1/2 and the pipe-A paths see instance 0 as before.
- **One KAPI table per instance** (`ctx` = the instance), and one `XeGfxExtDisplayNub` per instance (`fb-index` 1 / 2; the second is `XeGfxExtDisplayNub2` on XeGfxResident).
- **PLANE_SURF per pipe:** B 0x7119c, C 0x7219c. `xg_kms_update_joiner` reapplies the presented surface on every extended pipe after any commit, including unplug/replug of the other pipe.
- **X3p** still puts pipe A's accel frame back after each pipe B/C commit.
- **Boot:** every external connector is probed in order. The first connected one gets pipe B, the second pipe C. With only one at boot, pipe C starts *idle*:
  - no connector, link 0;
  - stand-in modes 3840x2160@60 + 1920x1080@60;
  - an uncommitted 4K placeholder.
  So its framebuffer starts offline with a 4K-sized scanout.
- **Hotplug (needs `xegfx-disp-hotplug=1`):** the 1 s poll runs per instance.
  - A linked instance watches its connector (two dead samples = unplug).
  - An unlinked one takes back its own connector, or at ext=3 any external connector no other instance holds (two live samples).
  - A monitor can therefore move between ports.
- **Audio:** ELD per transcoder (A2/A3 as before). Resume rewrites every external pipe's ELD.
- **KAPI scanout slots** go from 3 to 4 (panel, cursor, two externals) in a 2 GB GGTT window.
- **NVRAM clamp:** `xegfx-disp-ext` now allows 3.
- Gates 5b1869b3 / c208c250 / c208c250 pass. Built twice identically: `core-x4/XeGfx.kext` sha256 `c06d7fcec5584687f9c33c0637c4eb933505e8ef804c74360dc30b39617b5dd1` (UUID 6B09DBCC). Imports unchanged vs afac5f62.

**XeGfxDisplay 0.7.0 (patch 30 on 0.6.6):**
- XeGfxExtFramebuffer reads the nub's `fb-index`:
  - IOFBDependentIndex 1 or 2, under the panel's dependent ID;
  - accel head 5 or 6 (`xgGetScanoutInfo.head`);
  - log prefix `X3:` or `X3/2:`.
- It may start offline: the idle pipe C instance has `connected 0`, and comes online on the first hotplug.
- It answers IOGraphicsLib's own unscaled-timing IDs (0x8000xxxx) like X3q does for the panel, because every connect change now reprocesses three framebuffers.
- The panel's X3q fix is included.
- The gate rebuilds aca207b0. Built twice identically: `display-x4/XeGfxDisplay.kext` sha256 `1d1aacd8aaf6a167125ba1d441ea5b0875bfb0cb62a697f1490c8af8d57775df`. Same imports as 0.6.5.

**XeGfxAccel 0.1.14 (patch 31 on 0.1.13):**
- `kNvMaxFB` 7; head 6 = the XeGfxExtFramebuffer with IOFBDependentIndex 2.
- All head-5 paths take either external head:
  - the resource (vidmem over its scanout);
  - no colour LUT, no pipe-A vblank wait;
  - async copy with rotation;
  - the PLANE_SURF flip after each copy on *its* pipe (B or C).
- Two async copy workers, one per head. The S1 sleep gate waits for both.
- The boot arm registers head 6 after head 5 when XeGfxResident `XeGfxExtLevel` >= 3.
- New counter: `debug.nvaccel_iop_ok_h6`.
- The gate rebuilds 99923fcc and cab4c4f4 (0.1.13). Built twice identically: `accel-x4/XeGfxAccel.kext` sha256 `4935e2c94d551bc18c61b27ede5fdd1f075df69d6592137c002dff9956f8a5a5`. Warnings 41 = 41, imports unchanged.

**XeGfxAGDC:** no change. 0.1.1 already has `kAgdcMaxFB = 4` and lists every XeGfxExtFramebuffer by IOFBDependentIndex, so the expected slot table is `fbmap n=3`.

**Install (one change per boot, after 0.6.6 has been verified):**
1. `sudo bash install-extdisp-extend.sh core-x4`, then reboot. Still ext=2: everything must behave as today.
2. `sudo bash install-extdisp-extend.sh display-x4`, then reboot.
3. `sudo bash install-extdisp-extend.sh accel-x4`, then reboot.
4. `sudo bash install-extdisp-extend.sh ext 3` (with hotplug on), then reboot with the LG (USB-C) and the DELL (HDMI) both plugged in.

**Verify:**
- Core log: `X3 extend ON pipe B …` and `X3 extend ON pipe C …`, or `X4 pipe C idle …` when only one monitor is connected.
- XeGfxDisplay log: `X3: fb-index 1 …` and `X3/2: fb-index 2 …`.
- WindowServer's GPU wrangler lists three framebuffers.
- `sysctl debug.xegfx_agdc_fbmap` shows `n=3`.
- `debug.nvaccel_iop_ok_h5` and `_h6` both rise.
- Accel log: `boot-armed: X4 head 6 … registered and piped`.
- Then unplug and replug each monitor in turn. The others must stay live (`X3k … unplugged / replugged`, `pipe B` or `pipe C`).

**Rollback (reverse order):**
1. `sudo bash install-extdisp-extend.sh ext 2`, then reboot. `display`/`display-x3q`/`accel` refuse while ext=3.
2. `accel` (0.1.13), `display-x3q` (0.6.6), and `core-x4-back` (core-x3p; it also sets ext 3 -> 2). One per boot.

**Unproven / risks:**
- The whole three-display path is untested.
- WindowServer/IOAccelerator limits on a third accelerated framebuffer are unknown. If head 6 never gets a pipe, the second external display stays black but the others are unaffected.
- DBUF/CDCLK for 1200p + 4K + 1080p is i915's job; the X2 health check still guards pipe A.
- If XeGfxDisplay's pipe B framebuffer never presents within 30 s, the X3 watchdog drops X3 entirely (mirror on pipe B). Pipe C then stays on its placeholder until a reboot.
- X4 needs at least one external display at boot (as X3 always did).

## X3p (core 38354209, patch 27): eDP goes black after a USB-C (or HDMI) unplug/replug

**Symptom (boot 12-16 00:53:41, merged core 0fa8f707, ext=2):** the LG UltraFine (DP-3, 3840x2160@60) is unplugged and plugged back in. The LG gets a picture again, but the internal panel stays black.

**Root cause (proven from the log, not from the DDB):**
- Each X1/X3k pipe B commit also re-commits pipe A's primary plane, because adding or removing pipe B moves the DBUF/DDB and, for 4K60, CDCLK (172800 at boot -> 307200 with the LG).
- i915 then reprograms PLANE_SURF_1_A from its own plane state, which holds the placeholder fb.
- The J1 lines show it:
  - before the unplug, `PLANE_SURF A 0x86a04000` (the accel's frame, gen 4);
  - after the replug commit at 00:55:54.993, `PLANE_SURF A 0x17cb000` (the placeholder, gen 5).
- The accel writes PLANE_SURF_1_A only when its frame changes, so on a static desktop the eDP stays on the black placeholder.
- Why boot works: at the boot X1/X3 commit, A already holds the placeholder (`A 0x17cb000` before and after, 00:53:51). WindowServer's first frames (gen 3/4) then flip A to the accel's frames.

**What was checked and ruled out:**
- **DDB/DBUF:** the health line reads `ddb A 0..2006 / B 0..1976` with PLANE_BUF_CFG hw 0x07d50000 / 0x07b70000. That is byte-identical at boot (working) and after the replug. The ranges are per-DBUF-slice, so the pipes do not overlap. There were no underruns, and the commit took 80 ms (no flip_done timeout).
- **CDCLK:** 4K60 needs 537300 kHz / 2 pixels per clock = 268.65 MHz. i915 picked 307200 (max 652800), so CDCLK is not too low.

**Fix (patch 27, `xg_display_hook.c` only):**
- `xg_kms_ext_commit` and `xg_kms_ext_off` read PLANE_SURF_1_A before their commit.
- After a successful commit, if A was showing an accel frame and now shows the placeholder (i915's own GGTT offset of A's plane state), they write the saved value back. It latches at the next vblank, so there is at most one black frame.
- Nothing is written if A already held the placeholder (boot), if the accel flipped in between, or if pipe A is inactive.
- This covers the runtime replug, the unplug (`pipe B off`), XeGfxExtFramebuffer mode changes (`xg_x3_set_mode`) and the boot path.
- Log line: `kms: X3p <pipe B commit|pipe B off>: PLANE_SURF A placeholder 0x... -> accel frame 0x... restored (n), cdclk ...`.
- No new imports: the `nm -u` set is unchanged vs afac5f62.

**Build:** `bash build-core-x3p.sh`.
- Gates 5b1869b3 / c208c250 / c208c250 pass.
- Patch order: 22, 23, 24, 25, **27**, then shutdown-fast 20 (fastclose) last.
- Built twice, identical: `core-x3p/XeGfx.kext` sha256 `38354209cc8d0c51f894fda6879ead7c7eb56a7e048854cc89831095b99691fb`, UUID FD7132E9-6B3B-37BC-85EA-79EDEF7EE51E.

**Install (one change):** `sudo bash install-extdisp-extend.sh core-x3p`, then reboot. It requires the merged core 0fa8f707 to be installed now, and leaves the NVRAM gates unchanged.

**Verify:**
1. After the boot, unplug the LG and wait for `X3k DP-3 unplugged`.
2. Replug it. The eDP must keep its picture.
3. `log show --last 5m --predicate 'eventMessage CONTAINS "X3p"'` shows a `restored` line for each commit that had replaced A's frame.

**Rollback:** `sudo bash install-extdisp-extend.sh core-x3p-back` (puts back 0fa8f707), then reboot.

**Speculative:**
- If the accel is mid-flip while the commit runs, A can show a frame one step old until the next flip. It cannot show black.
- Pipe-A-only commits (A1 colour, T4) are not touched by this patch.

## X3r3: rotate without the menu (`tools/x3rotate`)

**Hardware result, 12-16 00:43, with 0.6.5:**
- IOGraphicsLib now probes scaled modes (`validate … scaled 1024x576/1024x768/1280x720 flags 0x0`); we reject those.
- There is no rotated probe and still no Rotation menu.
- `IOFBtv=Yes`. `IOFBTransform = 0`.

**What IOGraphicsLib does with rotation** (IOKitUser-1324.60.3 `graphics.subproj/IOGraphicsLib.c` and `IODisplayLib.c`; the current IOKitUser has only a stub, so this is the newest public logic):
- Rotated modes are built **only after a transform is selected**. `IOFBResetTransform` reads `IOFBTransform`. `IOFBInstallScaledModes` / `ScaledModeFromTransform` then add `transform & kIOScaleRotateFlags` to every mode's scaler flags, swap the scaled sizes, and require `kIOScaleCanRotate` in the scaler features.
- So the probes seen (flags 0) are what happens at transform 0. Whether the menu itself is offered is decided above IOGraphicsLib (SkyLight / System Settings `deviceSupportsRotation`), and that is not public.
- **The IOFBtv flag** is set for **any** EDID with a CEA-861 extension (`InstallCEA861EXT`: `addTVFlag = true`). Real Macs set it on HDMI monitors too, so it is unlikely to be the gate. An override plist that hides the CEA block would also drop HDMI audio and underscan, so it is not staged.

**`tools/x3rotate` (CLI, source `tools/x3rotate.c`, sha256 in SHA256SUMS):**
- It sends IOFramebuffer's own rotation request to XeGfxExtFramebuffer: `IOServiceRequestProbe(fb, kIOFBSetTransform 0x400 | transform << 16)`. This is the call displayplacer uses and the one the menu would end up in.
- `IOFramebuffer::requestProbe` → `selectTransform` → connect change → IOGraphicsLib rebuilds the modes with the rotate flags. Then our `validateDetailedTiming` / `setDetailedTimings` accept the rotated timings, `setDisplayMode` records the rotation, and the accel's head-5 worker copies rotated.
- **Usage (no sudo expected):** `~/hackintosh/usb/extdisp-extend-20261215/tools/x3rotate 90` (also 180, 270; `0` = back to normal).
- **Expect in the log:**
  - `X3: validate 1920x1080 scaled 1080x1920 flags 0x30 … -> OK`;
  - `X3: setDetailedTimings: … (N rotated)`;
  - `X3: rotation 0x0 -> 0x30`.
  - The DELL shows the desktop turned. If it is turned the wrong way, the 90/270 copy branches swap; tell me.
- **If nothing changes:** IOGraphicsLib on macOS 26 may no longer honour the transform for this framebuffer. Then rotation would have to be done in the compositor, which is a different project.

## X3r2 (XeGfxDisplay 0.6.5): no Rotation menu with CanRotate alone

**Hardware result, 12-16 00:37:** hotplug works. But there is no Rotation menu for the DELL.
- The ext framebuffer published `IOFBScalerInfo` features 0x20.
- The kernel log shows IOGraphicsLib only validated the two unscaled rasters (`validate 1920x1080 scaled 1920x1080 flags 0x0 … OK`, twice). It never called `setDetailedTimings`.
- Its `IOFBConfig` has no `IOFBDetailedTimings`. The panel's has them, and the panel publishes features 0x06 plus an `IOFBTimingRange`.
- So IOGraphicsLib does not run its scaled/rotated mode installation for this framebuffer. SkyLight's `deviceSupportsRotation` likely depends on that.

**0.6.5** (`8b1d4455b7797200d0f76bd533418affa39cfc6a1109b3ff65aa0d09c88b915a`, patch 08 rev 8):
- `IOFBScalerInfo` features = CanRotate | CanUpSample | CanDownSample (0x26), max = the largest mode dimension.
- It also publishes the panel's `IOFBTimingRange`, unchanged.
- `validateDetailedTiming` is unchanged: only same-size or axis-swapped (rotated) rasters are accepted, so real scaling is never offered. The head-5 copy cannot scale.
- Undefined symbols are unchanged.

**Install:** `sudo bash … display`, then reboot.
- Works with accel 0.1.12 or 0.1.13; both carry the rotated copy.

**Check:**
- System Settings → Displays → DELL → Rotation.
- `log show --last boot --predicate 'eventMessage CONTAINS "X3: validate" OR eventMessage CONTAINS "X3: setDetailedTimings" OR eventMessage CONTAINS "rotation"'`. Rotated timings show flags 0x30, 0x60 or 0x50, and `XeGfxExtRotation` appears in ioreg after you pick one.

**Not proven:** the exact SkyLight condition for showing Rotation. If it is still missing, the next suspects are:
- the `IOFBtv` flag IOGraphicsLib sets for this HDMI/CEA monitor;
- a missing `kIOFBTransformKey` capability bit.

## Sleep rebase (sleep-audit S1/S2) + hotplug/keepalive across sleep

**Merged core v2** `core-merged/XeGfx.kext` `0fa8f707a2b3d63d209bfbb678bb3566f30a7d8daee3bd8ddc401819e9edd84f` (UUID D5F34979-F52E-3DB1-A61A-95D74527499C). It supersedes a7f550ca and the sleep-audit bae06ed2.

Order: X3 rev 2 base, then 22 hotplug, 23 audio, **24 S2**, **25 X3k sleep**, then fastclose 20 last.
- **24 S2:** `sleep-audit-20261215/xegfx-core-pmtransition` patch 24, unchanged; it only touches `xg_i915_pm.c`. `xg_i915_pm_is_suspended()` is true from the first suspend step, so every adapter entry (X3 present/set_mode/vblank, cursor, backlight) stays off the display while it is torn down.
- **25 X3k sleep:** while suspended (now including the transition), the hotplug poll reads no register and resets its debounce. The first sample after wake compares the live state again and logs `kms: X3k wake: re-checking the external connector`. A monitor unplugged or plugged in during sleep is then handled like a runtime unplug/replug.
- **Build:** the gates (5b1869b3, c208c250, c208c250) pass, two builds give the same sha, and undefined symbols are identical to afac5f62.

**XeGfxDisplay 0.6.4** `f64401e9efbf672748e4bbb2cf979873e7065f5ee439b9fe93760e1abde90e35`:
- The external framebuffer's 1 s keepalive (present + connection check) does nothing while the framebuffer is below full power: display sleep, system sleep, and the transition.
- At power-on it re-presents and re-checks the connection, raising a connect change if the monitor changed while asleep.
- Undefined symbols are unchanged.

**XeGfxAccel 0.1.13** `cab4c4f4717be66eaa44d700c5a0891e5132451bc84fcca968d3358b4e88ca4e`: `patches/26-xegfxaccel-s1-sleep-gate-head5.patch` (sleep-audit patch 23 S1) on 0.1.12.
- `build-accel-s1.sh` gates on 09..14 + 16..21 = 0.1.12 99923fcc and rebuilds **exactly** the sleep agent's cab4c4f4, twice.

**Install** (one per boot; each accepts the earlier versions):
1. `… core-hotplug` (accepts afac5f62, bae06ed2, 20b60faf, 3fa2fd32, a7f550ca).
2. `… display`.
3. `… accel`.

**Use this kit rather than the sleep-audit installer's core/accel steps.** They install the same accel, but a core without hotplug/audio.

## ONE merged core: hotplug + HDMI audio + fastclose (`core-merged`)

`core-merged/XeGfx.kext` sha256 `a7f550ca94f22faa025eb9e4f8ee11429e9efcb1e597360b488ad8f44515ef78`, UUID 2CF2FED7-729C-3648-9D74-BD7E175A1EF5.

**It supersedes both** `core-x3k` (20b60faf, hotplug only) and `hdmi-audio-x3-20261215/core` (3fa2fd32, audio on X3 rev 1).

**Order** (`build-core-merged.sh`):
1. The shutdown-fast-x3 tree with X3 rev 2 (gates 5b1869b3 → c208c250 → c208c250).
2. `patches/22-xegfx-core-x3k-hotplug.patch`.
3. `patches/23-xegfx-core-hdmi-audio-x3-on-x3k.patch`: the hdmi-audio-x3 kit's patch 22 (dc985e3f…). It applies to rev 2 + hotplug without changes.
4. The shutdown-fast fastclose patch 20, **last**.

Built twice with the same sha. Undefined symbols are identical to afac5f62 and to 3fa2fd32.

**Patch 23 adds, on top of the audio patch:**
- **Unplug:** the X3k unplug forgets the written ELD (`gXgAudioEldBytes = 0`). The pipe-off commit already clears ELD valid in hardware.
- **Replug:** the X3k replug commit asks for audio, as the boot commit does at audio level ≥ 2; if refused, it retries without audio. When i915 accepts audio, it rewrites the hardware ELD and pulses the codec wake (`xg_audio_ext_eld`).

**Everything stays gated off by default:**

| NVRAM key | Effect |
|---|---|
| `xegfx-disp-hotplug` | unplug/replug |
| `xegfx-disp-audio` 1-3 | audio |
| `xegfx-disp-extend` | extended desktop |
| `xegfx-fastclose` | fastclose |

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh core-hotplug`, then reboot.
- It accepts as the current core: afac5f62, 20b60faf, 3fa2fd32 or this one.
- Rollback: `core-hotplug-back` (afac5f62).
- Do not also run the hdmi-audio-x3 kit's `core` step afterwards: that would put 3fa2fd32 back, which has audio but no hotplug.

## X3k (step 2 of hotplug-tc): unplug / replug the HDMI monitor at runtime

**Gate:** NVRAM `xegfx-disp-hotplug=1`, on top of `xegfx-disp-ext=1` + `xegfx-disp-extend=1`. Absent = connected-at-boot only, exactly as before.

**Core** `core-x3k/XeGfx.kext`, `20b60faf41a864700d10f008e97edaa95ec50001f4b853ef560d9080d18a3903`, UUID 4F0221A5-228C-318D-B425-C534A0FC55BA.
- **Base:** the shutdown-fast-x3 tree with X3 rev 2 (gate c208c250), then `patches/22-xegfx-core-x3k-hotplug.patch`, then the fastclose patch 20 **last**. That is afac5f62's content plus X3 rev 2 (30 s mirror fallback, present null-vma guard) plus X3k.
- **Build:** `build-core-x3k.sh`. It reruns that kit's gates 1-3, builds twice with the same sha, and has the same undefined symbols as afac5f62.
- **Polling:** a delayed work polls the external connector's live state every 1 s with `intel_digital_port_connected`, a register read with no DDC. K1 never enabled HPD interrupts, so this replaces them. Two equal samples flip the state.
- **Unplug:** pipe B off (the X2 off path), `connected 0`.
- **Replug:**
  - the EDID and modes are probed again;
  - pipe B is committed with the new preferred mode (X2 prepare + health);
  - `connected 1`;
  - a failed replug is retried every 5 s.
- **Reporting:** `getInfo.connected` and a generation counter (`reserved[0]`) report both. The mode list and EDID are now read under the mode lock.
- **Log lines:** `kms: X3k … unplugged / replugged …`.

**XeGfxDisplay 0.6.3**, `442cebf65305fef6ca85c0c27034de71404451f6f6f41aa8eb11e6605167dfd0` (patch 08 rev 5):
- XeGfxExtFramebuffer answers `kConnectionEnable/CheckEnable` with its online state.
- It implements `kIOFBConnectInterruptType` (IOFramebuffer registers `connectChangeInterrupt` there).
- Its 1 s keepalive reads `getInfo`. When the state or generation changes, it marks itself offline or online and calls the connect-change interrupt, so IOFramebuffer and WindowServer remove or re-add the display.
- On replug it rebuilds its mode list from the new EDID. Modes larger than the existing scanout are dropped.
- Rotation from 0.6.2 is kept. Undefined symbols are unchanged.
- The accel is unchanged: head 5 and its pipe stay registered while the display is offline.

**Install, one per boot:**
1. `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh core-hotplug` (now the merged core a7f550ca), then reboot. Behaviour is the same as now.
2. `sudo bash … display`, then reboot. Behaviour is the same as now, plus rotation.
3. `sudo bash … hotplug on`, then reboot with the DELL connected. Unplug it, wait about 3 s, and plug it back.

**Expect:** `kms: X3k hotplug poll armed`. On unplug, `X3k HDMI-A-1 unplugged` and `X3: hotplug: online -> offline … connect change sent`, and the DELL disappears from Displays. On replug, the `replugged` line and the display comes back.

**Rollback:** `hotplug off`. Or `core-hotplug-back` (afac5f62 back, gate deleted), or `display-back`.

**Not proven:**
- That WindowServer re-creates the display cleanly on a replug while the accel's head-5 pipe stays registered.
- That the live-status bit works without HPD enable. The boot probe's `live 1` suggests it does.

## X3j (accel 0.1.12): black screen / WindowServer crash loop on the 12-15 22:21 boot

**What happened:** accel 0.1.10, core afac5f62, HDMI connected. The boot log stayed on screen, and WindowServer crashed 5 times: SIGABRT in `CA::OGL::Context::push_surface`, plus 104× `copy_forward_region … 0xe00002c7`.

**Root cause** (kernel log 22:21:28-31, proven): a boot-arm race. It is not the 0.1.10 async path.
- The external framebuffer started at 22:21:28.637. Its `XeGfxL0Ready` (the accel's pairing gate) is published 3 s later, at about 22:21:31.64.
- The IOAccel family had already made a pipe for it on its own (`count grew`, pipe 1).
- The boot sequence ran at 22:21:31.617, about 20 ms too early. `deliverModeChangeIfPipesReady` found pipe 1's framebuffer not ready and refused the mode change for **every** pipe: `pipe 1 drives … (neither XeGfxL0Ready nor …) -- NOT delivering`.
- So the boot arm `FAILED` (`iop 0`, Metal never armed).
- `performTransaction` then answers `kIOReturnUnsupported` (0xe00002c7) to every WindowServer transaction, and WindowServer crash-loops.

**Who is affected:** every accel since head 5 existed (0.1.1 onward), whenever the timing goes this way. **That includes 0.1.9**, so `accel-back` is not a guaranteed recovery. The guaranteed safe state is `extend off`, after which no external framebuffer exists.

**Fix:** `patches/21-xegfxaccel-x3j-ext-pipe-not-ready-skip.patch` → XeGfxAccel 0.1.12, `99923fcc9728294a6dda6b3dceef8c3a067258ed827f617ad4137a33897976d4`. It includes 0.1.10's async worker and 0.1.11's rotation.
- A not-yet-ready pipe of the **external** framebuffer no longer blocks the mode change. Every other pipe gets it.
- The external pipe gets its mode change when the boot sequence's X3 step registers head 5, after its gate opens.
- Any other not-ready pipe still blocks, exactly as before.
- **Build:** `build-accel-x3j.sh`. The gate (09..14 + 16..20 rebuilds 0.1.11 4cf2c9d0) passes, two builds give the same sha, undefined symbols are unchanged, and warnings are 41 → 41.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`. It runs from any profile, because it only touches /L/E and the Aux KC. Then reboot into OCXE with HDMI connected.

**Expect:** `boot-armed: READY`, then `X3 head 5 (external display) registered and piped`. If the race hits, `deliverModeChange(…): pipe 1 is the external display, not ready yet` instead of `FAILED`.

## X3r: rotation for the external display (XeGfxDisplay 0.6.2 + XeGfxAccel 0.1.11)

**How macOS does it** (IOGraphics source `IOFramebuffer.cpp`, `IONDRVFramebuffer.cpp`):
- System Settings offers Rotation when the framebuffer's `IOFBScalerInfo` has `kIOScaleCanRotate`.
- A chosen rotation becomes the framebuffer's transform. IOGraphicsLib then hands the driver detailed timings whose scaler flags carry the rotation (90 = SwapAxes|InvertX 0x30, 180 = InvertX|InvertY 0x60, 270 = SwapAxes|InvertY 0x50), with `horizontalScaled/verticalScaled` = the rotated desktop. WindowServer renders that logical desktop.
- The pixel mapping is the one IOFramebuffer uses for the cursor (`transformLocation`): swap the axes first, then invert X and/or Y on the physical raster.

**XeGfxDisplay 0.6.2** (`patches/08` rev 4, `e5800bb855ae860f4c43648f0c01181e9a30af87ee8b84a9882897c57e7d6b25`; the panel framebuffer is unchanged):
- XeGfxExtFramebuffer publishes `IOFBScalerInfo` with `kIOScaleCanRotate` only (no up/down scaling).
- `validateDetailedTiming` accepts timings on one of the monitor's own rasters with rotation 0/90/180/270. The size must be the raster, or the swapped raster for 90/270, with no insets, borders or scaling.
- `setDetailedTimings` keeps those as extra modes (their `detailedTimingModeID`).
- `setDisplayMode` on such a mode records the rotation (modesetting only if the raster changes) and publishes `XeGfxExtRotation`.
- Pixel info reports the logical size (1080x1920 at 4 B/pixel for 90/270).
- `xgGetScanoutInfo.reserved` = the rotation flags.
- Undefined symbols are unchanged from 0.6.1.

**XeGfxAccel 0.1.11** (`patches/20-xegfxaccel-x3r-rotated-copy.patch`, `4cf2c9d052457fa5b45f6c45ed9f0fd5496a4bdd2923bf2ad550b33d6615b806`; it includes 0.1.10's async worker):
- The head-5 worker reads the rotation from `xgGetScanoutInfo` and checks the frame is the logical desktop.
- **180:** a reversed row copy.
- **90/270:** a transposing copy in 64x64 blocks of the destination. 90: dst(px,py) = src(py, PW-1-px). 270: dst(px,py) = src(PH-1-py, px).
- The rotated paths exist only in the async worker. With `xegfxx3sync=1`, a rotated mode shows nothing new.
- **Build:** `build-accel-x3r.sh`. The gate (09..14 + 16..19 rebuilds 0.1.10 d748861f) passes, two builds give the same sha, undefined symbols are unchanged, and warnings are 41 → 41.

**Install (accel first: an older accel cannot copy rotated frames):**
1. `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`, then reboot, and check the DELL works as before.
2. `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh display`, then reboot.
3. System Settings → Displays → DELL → Rotation.

**Rollback**
- `… accel-back` restores the accel the `accel` step replaced.
- `… display-back` restores the XeGfxDisplay that the `display` step replaced (0.6.1).

**Not proven on hardware**
- That IOGraphicsLib on macOS 26 builds the rotated timings exactly as described: CanRotate without up/down scaling. If the Rotation menu does not appear, the next step is to also publish `IOFBTimingRange` and the up/down scaling bits.
- The direction (clockwise vs counterclockwise) of 90/270 follows IOFramebuffer's own cursor mapping. If the picture is turned the wrong way while the cursor is correct, swap the two branches.
- Cost: a transposing copy is about 5-10 ms per 1080p frame on the worker.

## X3i (accel 0.1.10): the external display runs at ~5 fps

**X3h confirmed working (12-15 22:04):** the DELL shows the desktop, and windows can be dragged onto it. So the per-copy PLANE_SURF_1_B rewrite (a flip) was the missing piece. FBC is the likely reason; the FBC registers in the X3h log can confirm it.

**Why ~5 fps (measured live, 22:04 boot)**
- Head 5 did everything synchronously in `performTransaction`, on WindowServer's display thread:
  - wait for the composite's GPU mark: `surface_gpu_waits` 5204, `wait_max` 101 ms (the 100 ms timeout);
  - page the surface's private GPU copy off: 555 page-offs, avg 4.0 ms, max 105 ms, each a round trip through WindowServer's own page-off thread;
  - then the 8 MB copy, about 0.5 ms.
- `iop_txn_max_us` = 105 ms. While WindowServer waits there it presents nothing else, so display 1 stalls too.
- The pipe's completion also depended on head 4's flip worker being idle (`isTransactionComplete` checked only `nvAccelXeFlipBusy`).

**Change** (`patches/19-xegfxaccel-x3i-head5-async-copy.patch`, XeGfxAccel 0.1.10 `d748861f4394b5dadcfc049b4712d8da73bc97fc22a22b61850f017bdf4912db`):
- Head 5's `performTransaction` only queues the frame, newest wins; a replaced frame is completed immediately, unshown.
- A thread call does the wait, page-off, copy and PLANE_SURF_1_B rewrite, then calls `signalTransactionInterrupt` on the pipe.
- `isTransactionComplete` for head 5 now depends only on that worker.
- Head 4 is unchanged.
- Boot-arg `xegfxx3sync=1` restores the synchronous path.
- New sysctl `debug.xegfxaccel_x3` shows queued/done/dropped/late counts and worker/copy times.
- **Build:** `build-accel-x3i.sh`. The gate (09..14 + 16..18 rebuilds the installed 147a3295) passes, two builds give the same sha, undefined symbols are unchanged, and warnings are 41 → 41.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`, then reboot with HDMI connected.
- Rollback: `… accel-back` (restores 0.1.9).
- This also works with the shutdown-fast core afac5f62 installed: accel is independent of the core, and `extend on` accepts afac5f62.

**Check:** drag a window on the DELL, then `sysctl debug.xegfxaccel_x3`. Done should rise at the drag rate, with work last/max in single-digit ms.

**Still limited by:** each frame's own GPU composite + page-off latency (one frame in flight). The real fix is zero-copy flips on pipe B (stage B: flip slots + Tile4 plane layout for pipe B).

**FBC on pipe B:** not changed in the core this round. The per-copy flip works, and turning FBC off for pipe B in the core's extended commit needs a core rebuild, which must now be based on the shutdown-fast-x3 tree (afac5f62, patch 20 last). It can be done later if the flip-per-frame shows any cost.

**Rotation (not implemented, design only)**
- macOS offers Rotation when the framebuffer's `IOFBScalerInfo` has `kIOScaleCanRotate` (0x20). It then asks for modes whose detailed timing carries `kIOScaleRotateFlags` (90 = SwapAxes|InvertX, 180 = InvertX|InvertY, 270 = SwapAxes|InvertY) through `validateDetailedTiming` / `setDetailedTimings`.
- WindowServer then renders the desktop at the rotated size (1080x1920 for 90/270).
- XeGfxExtFramebuffer currently rejects detailed timings and publishes no scaler info, so no Rotation menu appears. The panel framebuffer has scaler info, but without the rotate bit.
- **Implementation plan:**
  - display kext: publish scaler info with CanRotate, accept the rotated detailed timings, and keep a rotated mode table, with pixel info at 1080x1920;
  - accel head-5 worker: copy with rotation (180 is a reversed copy; 90/270 is a transposing copy, about 4-8 ms per 1080p frame on the CPU);
  - alternatively, PLANE_CTL rotation 180 for linear planes. Intel needs Y/Tile4 for 90/270.
- Estimate: 1-2 days plus hardware testing. Not started, to keep this step's risk small.

## X3h (accel 0.1.9): flip pipe B after every copy, plus DBUF/FBC readback

**Hardware result, 12-15 21:40 boot**, with 0.1.8:
- The flush ran (6.9 ms a frame), but the DELL still showed only the top strip.
- So the CPU-cache explanation is not the cause, or not the only one. The flush is **off by default** now; boot-arg `xegfxx3flush=1` turns it back on.

**New lead** (from the i915 source, not yet proven on hardware): frame-buffer compression (FBC) on pipe B.
- Display 14 (`xe_lpdp`) has an FBC instance on every pipe (fbc_mask A..D).
- `enable_fbc` defaults to on, and FBC accepts linear planes on display 9 and newer.
- FBC scans its own compressed copy of the plane until a flip "nukes" it.
- The X1 mirror on the same pipe and monitor showed full frames: the accel rewrote PLANE_SURF_1_B with every frame there.
- X3 wrote PLANE_SURF_1_B once (plus the 1 s keepalive, which writes only when the value changed), and then CPU-copied into the buffer.

**Change in 0.1.9** (`patches/18`): after every head-5 copy, the accel writes PLANE_SURF_1_B back with its own value. That is a flip to the same surface, latched at the next vblank, exactly what the mirror path did. Boot-arg `xegfxx3nosurfwrite=1` skips it.

**Read-only diagnostics** (`X3h:` lines, first 3 copies and every 3600th):
- PLANE_BUF_CFG for planes 1-5 and the cursor on pipes A and B;
- PLANE_WM_1_B levels 0-7 and TRANS;
- DBUF_CTL S0-S3, MBUS_CTL, PIPE_MBUS_DBOX_CTL A/B;
- DE_PIPE_ISR/IMR/IIR/IER(B);
- frame counters A/B;
- PLANE_SURFLIVE A/B;
- TRANS_CONF B and TRANS_DDI_FUNC_CTL B;
- FBC A/B DPFC_CONTROL/STATUS;
- the count of PLANE_SURF_B rewrites.

**Build:** `build-accel-x3h.sh`. The gate (09..14 + 16 + 17 rebuilds the installed 0d7f5459) passes, two builds give the same sha `147a32959209f243db9078fd716bdcdd905217caf1de9c61ba5324af5cd1206e`, undefined symbols are unchanged, and warnings are 41 → 41.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`, then reboot with HDMI connected.

**Collect:** `log show --last boot --predicate 'senderImagePath CONTAINS "XeGfxAccel" AND (eventMessage CONTAINS "X3h" OR eventMessage CONTAINS "X3f")'`.

**How to read it**
- **The full desktop appears:** FBC, or some other plane state that only a flip refreshes, was the cause.
- **Still a strip:** the `X3h` lines show whether FBC B is enabled, how pipe B's DBUF slice and watermarks are set, and whether SURFLIVE B follows SURF B.

## X3g (accel 0.1.8): the copy sat in the CPU cache

**Hardware result, 12-15 21:27 boot**, with 0.1.7 X3f readback:
- **Plane 1 B is correct:** CTL 0x84000000 (enabled, linear, XRGB8888), STRIDE 0x78 (7680 B), SIZE 0x0437077f (1920x1080), SURF 0x82328000. PIPESRC_B matches. No underrun.
- **GGTT entries are correct:** the PTEs for pages 0, 1, 63, 64, 65 and 2024 all match `phys + page × 4096`.
- **The destination holds the frame:** read back through the CPU mapping, dst == src at every sampled row.
- But the DELL still shows only the top ~34 rows.

**Root cause (inferred from the evidence, mechanism not proven):** CPU writes through the scanout's kernel mapping stay in the CPU cache.
- The CPU readback sees the whole frame, but the display reads DRAM through uncached GGTT PTEs and does not snoop. So the display sees only the lines that were evicted: the top rows, written first.
- The core (`xg_vm.cpp`) asks `IOBufferMemoryDescriptor::inTaskWithPhysicalMask` for `kIOMapWriteCombineCache`. That option is documented for this class, so why the kernel mapping still behaves as write-back is not established. It may be that the contiguous allocation's kernel address keeps a write-back mapping. The core itself already calls `xg_vm_x_flush` after clearing this buffer at allocation, which points the same way.

**Fix:** `patches/17-xegfxaccel-x3g-scanout-clflush.patch` → XeGfxAccel 0.1.8, `0d7f545934b2d1169ad0398f00ceab6e56eb861561c7e72e76cb11f5b7927aef`.
- After every CPU copy into an XeGfx KMS or external scanout, the accel runs `clflush` over the whole frame, then `mfence`, so the frame is written to DRAM before the display reads it.
- Boot-arg `xegfxx3noflush=1` turns this off for an A/B.
- The X3f diagnostics stay, logged every 3600th frame, and now include the flush time.
- The panel's own flip path does not copy and is unchanged.
- **Build:** `build-accel-x3g.sh`. The gate (09..14 + 16 rebuilds the installed b2d85adb) passes, two builds give the same sha, undefined symbols are unchanged, and warnings are 41 → 41.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`, then reboot with HDMI connected.
- Rollback: `… accel-back` (restores 0.1.7).

**Expect:**
- The full desktop on the DELL.
- In `log show --last boot --predicate 'senderImagePath CONTAINS "XeGfxAccel" AND eventMessage CONTAINS "X3f"'`: `X3g flush on, last … us`, estimated 1-3 ms per 1080p frame.

**Proper long-term fix (not done here):** a core change that guarantees an uncached or write-combining kernel mapping for KAPI scanouts, for example a separate `xg_vm_x_map_phys(..., WC)` mapping of the same physical range. Then no flush is needed. That changes the panel scanout's mapping too, so it is a separate, gated step.

## X3f (accel 0.1.7, diagnostics only): DELL shows only the top ~34 rows

**Hardware result, 12-15 20:28 boot**, with AGDC 0.1.1:
- The pipeline runs: `fbmap n=2`, `iop_ok_h5` 492.
- A screenshot of display 2 is complete and correct, but the DELL shows only a strip of about 30 rows at the top; the rest is black.

**What is already known**
- Head 5 copies full 1920x1080 frames, row 7680, BGRA, from linear surfaces.
- `PLANE_SURF B` = 0x80000000, which is the external scanout's GGTT address.

**Lead:** about 34 rows × 7680 B ≈ 256 KiB, which hints at a 256 KiB boundary somewhere between the copy and the display fetch. Candidates:
- GGTT PTEs past page 63;
- the plane registers;
- a FIFO underrun on pipe B;
- the destination contents.

**The 0.1.7 build only adds read-only logging** (`patches/16`), on head 5's first 3 copies and every 600th:
- **Pixels:** source and destination at rows 0/16/33/34/40/100/540/1079, the destination read back after the copy.
- **Plane 1 B registers:** CTL, STRIDE, POS, SIZE, SURF, OFFSET, BUF_CFG; plus PIPESRC_B and DE_PIPE_IIR(B), whose bit 31 is underrun.
- **GGTT PTEs** of the scanout for pages 0, 1, 63, 64, 65 and 2024, checked against `phys + page × 4096`.
- **Build:** `build-accel-x3f.sh`. The gate (09..14 rebuilds the installed 4c27276c) passes, two builds give the same sha `b2d85adbc7ba1ecf43b81f6015b70d1707e59091ee692a3313526922486afb66`, undefined symbols are unchanged, and warnings are 41 → 41.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`, then reboot with HDMI connected.

**Collect:** `log show --last boot --predicate 'senderImagePath CONTAINS "XeGfxAccel" AND eventMessage CONTAINS "X3f"'`.

**How to read it**
- **dst ≠ src below row 33:** the copy or its mapping is at fault.
- **dst = src but PTEs from page 64 say MISMATCH:** the GGTT is at fault (fix in the core).
- **Underrun bit set, or SIZE/STRIDE not 1079/1919 and 0x78 (7680/64):** pipe B's plane or bandwidth is at fault.
- **All of the above fine:** the display fetch itself is at fault. The next step would be a cached-PAT or shmem-backed scanout.

## X3e (rev 6, XeGfxAGDC): CoreDisplay has no display pipe for the external display

**Hardware result, 12-15 20:22 boot.** Installed: display 0.6.1, accel 0.1.6. The DELL is still black.

**What is fine now**
- Pipe 1 is active and has its buffer.
- The external framebuffer is opened, `IOFBServerReady`, mode 1 set, and has its `AppleDisplay`.

**What fails**
- WindowServer: `[ERROR] - Unable to find display pipe for IOFB service / regID: 0x13703 / 0x100000665`. That registry ID is the XeGfxExtFramebuffer.
- Only one `IOAccelDisplayPipeUserClient2` stays open.
- `debug.xegfx_agdc_fbmap = "n=1 [0]id 0x100000650"`, `debug.xegfx_agdc_maxfb = 1`.

**Root cause (from the log and the AGDC source)**
- WindowServer builds one display pipe per framebuffer in the AGDC's 0x980 reply.
- XeGfxAGDC's slot table enumerates only `IONDRVFramebuffer` and `XeGfxFramebuffer`, so the external framebuffer is never in it.
- The `CoreDisplay::DisplayPipe` hash-insert `[ERROR]` while building FB 2 is still there in this boot, most likely the same missing entry. The dependent-index change (X3d) is still needed: the slot table is indexed by `IOFBDependentIndex`.
- The `Setting offline display 0x00000000 main in CGXConstructVirtualFramebuffer` errors also appear with one display. They come from WindowServer's virtual-framebuffer setup before any display exists and are not the cause.

**Fix:** `patches/15-xegfxagdc-x3e-ext-framebuffer-slot.patch`. This gives XeGfxAGDC 0.1.1, `8740bef4162dbfecc4f96f4f2e5eb037dd6d0144768ac51fc74d0e81799b6032`.
- The slot-table scan also lists `XeGfxExtFramebuffer`. Its existing eligibility rule (registered + `XeGfxL0Ready`) applies, and it goes into slot 1.
- The AGDC's own head selection keeps the two old classes, so the panel stays the head.
- **Build:** `build-agdc.sh`. The gate (unmodified rebuilds the installed dda3c30e) passes, two builds give the same sha, undefined symbols are unchanged, 0 warnings.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh agdc`, then reboot with HDMI connected.
- It saves 0.1 to `/var/db/hp-xegfx-extdisp-extend/XeGfxAGDC.kext`.
- Rollback: `… agdc-back`.

**Expect**
- `debug.xegfx_agdc_fbmap = n=2 [0]id … [1]id …`.
- No `Unable to find display pipe` in the WindowServer log.
- `debug.xegfxaccel_pipe_perform` > `iop_xe_flips`, and `iop_ok_h5` > 0.

**Not yet checked:** the K5 link/caps answers for slot 1 use the AGDC's built-in timing fallback, because no `NVRMTiming` is published. The panel's slot uses the same fallback, so this may be fine. If `AGDC K5: … index 1 NOT answered` lines appear, publishing `NVRMTiming` from XeGfxExtFramebuffer is the next step.

**Software fallback (staged, not applied):** `bash oc-bootarg-x3.sh add xegfxx3noaccel=1`, then reboot.
- It edits OpenCore's boot-args in `EFI/OC` and `EFI/OCXE`, with a backup and ocvalidate.
- The external display then gets no accelerator head, so WindowServer would draw it unaccelerated into its aperture (pipe B's buffer).
- Try it with XeGfxAGDC 0.1 (`agdc-back`), so CoreDisplay does not expect an accelerated pipe for it.
- Undo: `bash oc-bootarg-x3.sh remove xegfxx3noaccel`.

## X3d (rev 5, display only): pipe 1 active, but WindowServer still sends it nothing

**Hardware result, 12-15 20:12 boot**, with accel 0.1.6:
- The kernel side now works: `GATES … pipe 1 active(+0x298) = 1`, and head 5 has a vidmem over its scanout (`initFramebufferResource(head 5…) -> vidmem … phys 0x31894000 1920 x 1080`).
- But WindowServer still never submits a frame for it: `pipe_perform` 1195 = `iop_xe_flips` 1195; `iop_ok_h5`, `iop_fail` and `iop_empty` are all 0.

**What the WindowServer log shows**
- The GPU wrangler sees both framebuffers: `fb0:0 …/XeGfxIntelKMSFramebuffer`, `fb1:1 …/XeGfxExtFramebuffer`.
- While building `FB 2 of 2`, CoreDisplay logs an `[ERROR]` whose backtrace is in a `hash_table<unsigned long long, CoreDisplay::DisplayPipe>` insert inside `CoreDisplay::Framebuffer::Framebuffer`. That is a failed insert, i.e. a key that is already present.
- So display 2 has no CoreDisplay DisplayPipe, and nothing is composited for it.

**Cause (inferred from that backtrace)**
- Rev 1/2 published `IOFBDependentID …0002` with `IOFBDependentIndex 0`. That is the same dependent index as the panel (`…0001` / 0).
- The DisplayPipe key per GPU is most likely derived from the dependent index.

**Fix:** XeGfxDisplay 0.6.1, `833a642d2c392c144e20c35ff85d15eb0162e42508966e3bbc51dce9e5956654`, patch 08 rev 3.
- It publishes the panel's dependent ID with `IOFBDependentIndex 1`: two heads of one controller, as Apple's own framebuffers do.
- Boot-arg `xegfxx3depid=2` gives the old layout back for an A/B.
- **Build:** the gate (aca207b0) passes, two builds give the same sha, and undefined symbols are the same as the installed rev 2.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh display`, then reboot with HDMI connected.

**Expect**
- No `[ERROR]` between `Creating FB 2 of 2` and `Created FB 2 of 2` in the WindowServer log.
- `debug.xegfxaccel_pipe_perform` > `debug.xegfxaccel_iop_xe_flips`.
- `xegfxaccel_iop_ok_h5` > 0.

**If it is still black:** the next suspect is that XeGfxAGDC does not list the external framebuffer, because it enumerates only XeGfxFramebuffer. The fix would be to add XeGfxExtFramebuffer to its class list (a XeGfxAGDC rebuild, not staged yet).

## X3c (rev 4, accel only): pipe 1 still inactive after X3b

**Hardware result, 12-15 20:03 boot**, with accel 0.1.5 a56ec756 (09..13, including X3b):
- The mode change now reaches pipe 1: `delivering … (pipes 2)`, then `initFramebufferResource(head 5)` runs.
- But `initFramebufferResource` took the CPU-only branch and returned NULL.
- `GATES: pipe 1 active(+0x298) = 0`, while pipe 0, which has a vidmem resource, = 1.
- Still `pipe_perform` 2249 = `iop_xe_flips` 2249 and `iop_ok_h5` 0.

**Root cause:** a display pipe with no framebuffer resource is never activated, so the CPU-only path (copied from NMIntelFB) cannot work for head 5.

**Fix:** `patches/14-xegfxaccel-x3c-head5-fb-resource.patch`. This gives XeGfxAccel 0.1.6, `4c27276c5c750a2377182b7b366b7066912a06fd6e63f8917f7189f777472c67`.
- Head 5 gets a vidmem over its own scanout, as head 4 does.
- Frames still go only through the copy path: head 5 never flips and never touches pipe A.
- Boot-arg `xegfxx3cpuonly=1` restores the old NULL resource.
- **Build:** `build-accel-x3c.sh`. The gate (09..13 rebuilds a56ec756) passes, two builds give the same sha, undefined symbols are unchanged, and warnings are 41 → 41.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`, then reboot with HDMI connected.
- It saves 0.1.5 to `/var/db/hp-xegfx-extdisp-extend/x3b-prev`.
- Rollback: `… accel-back`.

**Expect:** `GATES … pipe 1 active(+0x298) = 1`, `xegfxaccel_iop_ok_h5` > 0, and a picture on the DELL.

**Fallback if it is still black:** boot-arg `xegfxx3noaccel=1`. It leaves the external display unaccelerated, so WindowServer would draw it in software into the aperture, which is pipe B's buffer. Setting it means editing OpenCore boot-args (backup + ocvalidate); it is not staged.

## X3b (rev 3, accel only): the second display was listed but stayed black

**Hardware result, 12-15 18:52 boot.** Installed: core 2edff6a7, display 904c628d, accel 0.1.2 bb028fe3. macOS listed both displays (DELL U2419HC 1920x1080 Online) and the pipe-B scanout was presented (`X3 present handle 0x202 -> PLANE_SURF B 0x82328000`), but the monitor was black.

**Root cause (from the live state):**
- Head 5 was registered and got pipe 1: `index 5 -> pipe 1`, heads published/registered/piped all 0x30.
- But `GATES after deliverModeChange: pipe 1 active(+0x298) = 0`, while pipe 0 = 1.
- `deliverModeChange()` only ever called `display_mode_will_change(0)` / `did_change(0)`, and the family's argument is a pipe index.
- Pipe 1 was never activated, so WindowServer sent it no transactions: `pipe_perform` 2940 = `iop_xe_flips` 2940, all head 4; `iop_ok_h5`, `iop_fail` and `iop_empty` are 0.
- So nothing ever wrote the external scanout.

**Fix:** `patches/11-xegfxaccel-x3b-modechange-all-pipes.patch`, on top of the installed 0.1.2 (d035794a + 09 + gpu-sensors 10). This gives XeGfxAccel 0.1.3, `10eb6f93353be133459d18b733e2e2d615000a6d69160f32f1b5afad17a92995`.
- The mode change now goes to every pipe. With one pipe (no X3) that is exactly the old (0, 0) call.
- **A/B boot-arg `xegfxx3noaccel=1`:** XeGfxExtFramebuffer is not given a head or pipe. WindowServer then treats the external display as unaccelerated, and may draw it in software straight into the aperture, which is the pipe-B scanout.
  - Getting it onto the command line requires editing OpenCore's boot-args, so this is a diagnostic only.
- **Build:** `build-accel-x3b.sh`. The gate (09 + 10 rebuilds bb028fe3) passes, two builds give the same sha, undefined symbols are unchanged, and the warning count is 41 → 41.

**Install:** `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh accel`, then reboot with HDMI connected.
- It saves 0.1.2 to `/var/db/hp-xegfx-extdisp-extend/x3b-prev`.
- Rollback: `… accel-back`.

**Expect:**
- `GATES after deliverModeChange: pipe 1 active(+0x298) = 1`.
- `debug.xegfxaccel_iop_ok_h5` rising.
- A picture on the DELL.

**Not yet proven:** whether the frames copied for head 5 are linear. If the image is scrambled, stage B (tiled flip) is needed.

## Reinstall after rev 1 (the installed state on 12-15 18:29)

1. `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh display`
   - This is the fix that matters.
   - Reboot with the gate still on and the HDMI connected.
2. Next boot: `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh core`
   - This adds the mirror fallback.
   - Reboot.

The installer accepts the rev 1 hashes as the current state. Its backups from the first install (0.5.1, 0.1, the video-system core) are kept.

## Install (you, with sudo): one change per boot, HDMI connected before power-on

**Prerequisite:** today's state, which is core 5b1869b3 + `xegfx-disp-ext=1` with a working mirror.

1. `sudo bash ~/hackintosh/usb/extdisp-extend-20261215/install-extdisp-extend.sh core`
   - Installs through `arc-xegfx/install-video-system.sh core` (Aux KC).
   - Reboot. The mirror should behave exactly as today.
2. `sudo bash …/install-extdisp-extend.sh display`, then reboot. Nothing changes.
3. `sudo bash …/install-extdisp-extend.sh accel`, then reboot. Nothing changes.
4. `sudo bash …/install-extdisp-extend.sh extend on`, then reboot. Extended desktop.

Steps 1-3 are inert with the gate off, which is why each one should look identical to today.

## Verify (no root)

Run `bash …/install-extdisp-extend.sh status`. Expect:

**Kernel log**
- `XeGfx: X3 extended desktop armed`.
- `kms: X3 extend ON pipe B HDMI-A-1 1920x1080@60 pitch 7680, N mode(s), EDID 256 B`.
- `kms: X2 health … -> ok`.
- `XeGfx: X3 extended-display nub published`.
- `XEGFX_DISPLAY: X3: … scanout handle …` and `present (start): 0x0`.
- `kms: X3 present handle … -> PLANE_SURF B …`.

**Accel**
- `boot-armed: X3 head 5 (external display) registered and piped`.
- Bit 0x20 set in the published, registered and piped head masks, i.e. 48.
- `xegfxaccel_iop_ok_h5` rising while the external display changes.

**System Information:** two displays, with the external one not Main and Mirror Off. Arrange them in System Settings → Displays.

**Failure signatures to send back:**
- `X3 … mirroring instead`.
- `present (…): 0xe00002…`.
- `head 5 … not ready` / `NOT piped`.
- A black external display while `xegfxaccel_iop_ok_h5` rises. That means the plane is not on the scanout.
- A scrambled image. That means Tile4 surfaces, so stage B is needed.

## Rollback

- **Fastest:** `sudo bash …/install-extdisp-extend.sh extend off`, then reboot. You are back to the X1 mirror. Or delete `xegfx-disp-ext` as well for the internal panel only.
- **Full:** `sudo bash …/install-extdisp-extend.sh restore`, then reboot.
  - It deletes the gate.
  - It puts back the saved XeGfxDisplay 0.5.1 and XeGfxAccel 0.1 (from `/var/db/hp-xegfx-extdisp-extend`).
  - It puts back core 5b1869b3 from `../extdisp-fix-20261215/core`, all with one Aux KC rebuild.
- **If there is no desktop:** clear the gate from the OpenCore NVRAM reset or the Recovery Terminal (`nvram -d xegfx-disp-extend`). With the gate off, every kext takes its old path.

## Sources

- Working copies are in `~/hackintosh/src/extdisp-extend/`:
  - `pa/{a,b}`: the core files before and after;
  - `disp-base` / `disp-new`;
  - `accel-base` / `accel-new`.
- Other agents' trees were only copied (`cp -Rc`).
