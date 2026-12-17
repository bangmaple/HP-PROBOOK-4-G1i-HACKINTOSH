# ui-smooth-20261216: XeGfxAccel 0.1.24 (X11 + X12 copy-ahead) and a WindowServer async-upload knob

Staged only. Defaults are safe: X11 off (X12 only acts with X11 on), and the XeMTL knob is absent.

## 0.1.23 X11 hardware result and what the timeline shows (12-16 17:48-17:53)

- User: "smoother a bit". X11 engaged; 3334 to 12640 shadow frames, 99 % early-signalled; copy avg 0.76-0.83 ms (max 6.3); 0 latch fails.
- Timeline during activity (n=200): gap median 17.7 ms (p90 33.7); q->pop median 6 us (p90 37); pop->mark 1.9 ms; mark->arm (= copy + colour/map) 1.4 ms; arm->latch 12 ms; signal->next median 14.5 ms (p10 8.6, p90 30).
- **Two regimes appear in the rows:**
  - **WindowServer faster than the panel** (runs at about 60 fps, gaps alternating 12/20 ms): each frame waits 9.6-15.5 ms in the queue for the previous shadow's latch (q->pop). WindowServer then submits its next frame **37-406 us after our signal**, so it was blocked on our completion.
    - *Fix (X12):* copy the next frame and complete its transaction while the previous shadow waits for its latch. This needs a third shadow; arming stays strictly after the previous latch. WindowServer gets its completion up to about 15 ms earlier and can run 2-3 frames ahead, which absorbs its jitter.
  - **WindowServer slow** (gaps 25-75 ms, q->pop about 0, signal->next 17-72 ms): our pipeline is idle; WindowServer itself is late.
    - XeMTL evidence: the cw census logs 94-180 synchronous surface uploads (staged path, host-in 0) per census window. Each one is a Vulkan submit **plus a GPU wait** on WindowServer's thread (`nvmtl_vk_image_write` -> `nvmtl_vk_submit_wait_at`). The 16:46 WindowServer CPU report had 50 % of samples in this path.
    - *Fix:* the XeMTL knob below.
- **GT clock:** act 1300-1800 at req and min 1800 during activity (samples of 500 are RC6). Not a limiter.
- **Hold fallbacks:** 27 are E2-style reconfiguration holds (display wake, adapter present). Harmless.
- **Hypothesis 1 (3-shadow mailbox that re-arms the newest frame before vblank):** not needed for throughput. Queued frames are already armed at the first vblank after the previous latch. Re-arming would only drop frames (lower latency, same fps), and an arm racing the vblank (i915 vblank evasion) adds risk for little gain. X12 takes the useful part: the third shadow plus an early completion.
- **Hypothesis 2 (vblank timestamps):** vblanks come from the i915 interrupt with i915's timestamps (XeGfxDisplay E3). There is no evidence of phase errors. A WindowServer sample is still needed to see where it waits on slow frames: `capture` below (needs sudo; `sample` cannot attach to WindowServer without root).

## X12 (patch 46, XeGfxAccel 0.1.24 = 0.1.23 + 46)

- **Three shadow buffers** (27.6 MB wired once engaged). After an early-signalled shadow arm the worker no longer waits for its latch. The next frame's composite wait, copy (into the shadow that is neither live nor pending) and transaction completion happen first. Only its arm waits for the pending latch (`nvX11Finalize`, bounded 25 ms from that arm, on timeout the previous buffer is restored and X11 is off for the boot).
- **When the queue is empty,** the worker waits for the pending latch before idling, but takes a newly queued frame immediately.
- **Fallbacks:** any non-X11 frame and every fallback finalize the pending shadow first.
- **Completion safety:** a completion is only early while no WindowServer surface is visible or pending (front chain empty), as in X11.
- **Switches:** `debug.xegfxaccel_x12_on` (runtime A/B), boot-arg `xegfxx12=0`. The default is 1, but it acts only when X11 is on (X11 default off).
- **Status:** `debug.xegfxaccel_x11` now also prints "X12 on: copied ahead N, latch wait last/max, pending".
- **Build:** `bash build-accel-x12.sh` rebuilds 0.1.21 4a61b479, 0.1.22 b08b4934 and 0.1.23 51b4464a bit-exact, then builds 46 twice. No new warnings or undefined symbols.
  **accel-x12/XeGfxAccel.kext = 57d9411e3111f077e2a7a03fcc970b8289cb7f0be4696a01b20afd220fe83794**

## WindowServer async surface uploads: no binary patch needed

- **The knob already exists:** the installed XeMTLDriver 11f3e8b3 has the same logic as our source `nvmtl_async_surface_upload()`. Disassembly at 0x3035b: `getenv("XEMTL_ASYNC_SURFACE_UPLOAD")`; if its first char is '1' then ON; with no variable it is OFF only for getprogname()=="WindowServer".
- **It can be set from a file:** the driver reads knobs from **/Library/GPUBundles/xemtl/nvrm610.conf** (KEY=VALUE, keys must start with `XEMTL_`; constructor at 0x280bb: strncmp "XEMTL_", then setenv). So `XEMTL_ASYNC_SURFACE_UPLOAD=1` in that file turns async uploads on in WindowServer. No other process changes (apps already default ON).
- **What it does:** the CPU copy into the driver's own staging buffer is still done under the IOSurface lock. Only the GPU copy is queued, ordered before the sampling draw by queue order and a barrier, and finished before any readback or re-upload. This is the same machinery as the async texture upload already ON in WindowServer.
- **Risk:** WindowServer content glitches (stale or garbage window contents) if ordering is wrong in WindowServer's queues. The original authors excluded WindowServer without a stated reason.
- **Rollback:** `ws-async-off` + reboot. If WindowServer will not come up, boot the OC profile (XeMTL is not loaded there) or Safe Mode and run `sudo rm /Library/GPUBundles/xemtl/nvrm610.conf`.

## Install / test (one change per boot; each step reversible)

```
U=~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh
sudo bash $U accel-x12          # 0.1.23 -> 0.1.24, reboot; then: sudo bash $U x11-on
#   test Mission Control / scrolling; A/B instantly: sudo bash $U x12-off / x12-on
sudo bash $U capture            # run while Mission Control is animating; saves capture-<time>/ (WindowServer sample etc.)
sudo bash $U ws-async-on        # separate boot: WindowServer async uploads; reboot; then test again + capture
bash $U status                  # timeline summary, X11/X12 counters, conf knob, 'async surface upload ON' for WindowServer pid
```

Rollback order: `ws-async-off` (reboot), `accel-x11` (0.1.23) or `back` (0.1.21, Aux KC rebuild, reboot).

**Expected (not yet measured):**
- X12: in the WindowServer-faster regime, WindowServer is no longer blocked about 10-15 ms per frame. Fewer 33 ms gaps when its frame time jitters around 16 ms.
- ws-async: WindowServer frames with surface updates (window snapshots, video, Mission Control thumbnails) no longer stall on a GPU round trip per upload. Lower WindowServer CPU and fewer slow frames.

---

# (previous) 0.1.23 X11

Staged only (installed by the user: 0.1.22 at 12-16 17:2x). Every new mode is **off by default**.

## 0.1.22 X10 hardware result (12-16 17:20): use counts do not protect the visible surface

- `X10 off: frames 23, early signals 23, holds 24/24, hazards 8, last off reason 8 hazards`. It auto-disabled after 0.8 s.
- Kernel log: hazards alternate between **surface 28 and surface 5**, one every 12-19 ms (17:20:25.624 to .735).
- Each hazard is the *visible* front (`s == gX10Front`, while the next frame was armed but not latched). None was the armed surface.
- So WindowServer used only 2 display surfaces here. On an early completion it drew straight into the surface still being scanned, ignoring `increment_use_count()`. An early signal is therefore never safe while a WindowServer surface is on screen.
- The coordinator's option (a), signalling early only when the next surface is free, never applies with 2 surfaces. It is E2's ring logic, which is already in the code and off.

## Options weighed for 0.1.23

- **(a) Per-frame early signal when the next pick is free:** with 2-surface rotation the next pick is always the visible surface, so this is never applicable.
- **(c) Reduce arm->latch:** arm->latch is the wait for the next vblank after a WindowServer submit (WindowServer submits about 2-6 ms after a vblank). A PLANE_SURF write latches only at vblank, so arming later cannot make the latch sooner.
  - Latch detection already signals within 3 us (median latch->sig), on a 250 us poll.
  - Async (immediate) flips tear and on gen12+ need tiled buffers (ours are linear). Not taken.
- **(b) Copy into driver-owned buffers: implemented as X11.** It is the only way to release WindowServer's surface before the latch without relying on WindowServer's surface choice.
  - Cost measured in userland on this CPU for one 1920x1200 frame (9.2 MB): memcpy 0.55-0.65 ms, non-temporal-store copy 0.38-0.44 ms.
  - clflush of the destination would cost 13-19 ms, so it is avoided by using non-temporal stores.

## X11 (patch 45, XeGfxAccel 0.1.23 = 0.1.22 + 45)

- **Per frame, internal panel, while engaged:**
  1. Wait for the composite mark, as before.
  2. Page-off check.
  3. Copy the WindowServer frame with `movnti` (general registers, no FPU/SSE state, no clflush, `sfence` before the arm) into one of two wired shadow buffers (2 x 9.2 MB, allocated once in the worker, never freed).
  4. Map the shadow into a free GGTT flip slot and write PLANE_SURF.
  5. If the panel already scans a shadow, **signal the transaction right after the copy (before the latch)**. No WindowServer surface is scanned, so WindowServer may reuse both of its surfaces.
  6. Wait for the latch as before, so arming stays serialized.
  - The first shadow frame (the panel still on a WindowServer surface) is signalled after its latch, as in 0.1.21.
- **Adaptive (`1`):** engages after 3 frames in a row queued less than 34 ms apart (animation, scrolling, video). It falls back to zero-copy after a gap over 100 ms, so an idle desktop costs nothing.
- **Always (`2`):** for testing. Tile4/CCS frames, stride mismatch, allocation or map failure all fall back to the normal arm for that frame (counted by reason).
- **Safety:**
  - Same reconfiguration holds as X10 (boot 60 s, mode change, adapter present) and off at shutdown.
  - A latch timeout restores the previous buffer and turns X11 off for the boot.
  - Shadows are never freed, so nothing scanned can be freed.
  - No new undefined symbols at all compared with 0.1.22 (IOBufferMemoryDescriptor and kernel_task were already imported).
- **Gate:** `sudo sysctl debug.xegfxaccel_x11_on=1|2|0`, or boot-arg `xegfxx11=1`. The default is 0.
- **Status:** `sysctl -n debug.xegfxaccel_x11` shows shadow frames, early signals, copy last/max/avg us, latch fails, fallbacks by reason, live shadow and the off reason.
- **Expected effect (not measured):** WindowServer gets its completion about 1 ms after handing over a frame instead of 7-15 ms later. That gives 2 frames in flight, so WindowServer jitter up to about one refresh no longer drops 60 -> 30 fps.
- **Expected cost:** about 0.5-1 ms of one CPU core per frame (about 3-6 % of a core at 60 fps), only while engaged, plus 1.1 GB/s of memory traffic while engaged.

## Build

`bash build-accel-x11.sh`: the chain rebuilds the installed 0.1.21 4a61b479 and 0.1.22 b08b4934 bit-exact, then applies patch 45 and builds it twice (reproducible). Warnings 41 = base, no new undefined symbols, 8 movnti and no XMM in the copy.
**accel-x11/XeGfxAccel.kext = 51b4464a4455e96f5f571453d45993f48946c2a2993f655edcd81b54474bc23f** (0.1.23).

## Install / test / rollback (user, one change per boot)

```
sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh accel-x11    # 0.1.22 (or 0.1.21) -> 0.1.23; X11 off
# reboot; bash install-ui-smooth.sh status  -> on disk 51b4464a, loaded 0.1.23, desktop as before
sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh x11-on       # adaptive, no reboot
#   Mission Control, 3-finger swipes, window drag, scrolling Safari/Finder, a 60 fps video
bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh status            # X11 frames/early signals rising, latch fails 0
sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh x11-off      # instant A/B
sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh back         # 0.1.21 back + Aux KC rebuild, reboot
```

**What to look at:**
- **Timeline during an animation:** frame-gap median about 16.7 ms and p90 under 25 ms, with early-signalled (e=1) frames in the timeline.
- **X11 counters:** copy avg about 1 ms or less.
- **Display:** no tearing or flicker, and no stale frames. A stale or garbage frame would mean the CPU read the WindowServer surface before the GPU's data was visible; say so.
- **WindowServer CPU:** about the same, with kernel_task a few % higher while engaged.

**Risks:**
- **Stale or garbage frames:** if a WindowServer surface's newest pixels are not yet visible to the CPU, which would be a coherency problem. The CPU copy path for the external heads reads the same kind of surfaces after the same mark and page-off steps, and that path is in use. Mitigation: `x11-off`.
- **Memory:** 18 MB wired once engaged.
- **New code on the display path:** enable at runtime before adding the boot-arg.

## XeMTL per-texture submit (second bottleneck): evaluated, not staged

- **The issue:** WindowServer's surface-in goes through `nvmtl_vk_image_write` / `nvmtl_vk_image_xfer_host`. Each does one queue submit **and a wait** (`nvmtl_vk_submit_wait_at`) per changed surface. Our source's async upload deliberately excludes WindowServer ("Apps only: WindowServer's surfaces keep the synchronous upload"), and the host-import path is synchronous for everyone.
- **Why not staged:** the installed XeMTLDriver is **Honor's prebuilt binary** (d7b6dcaa + 422/usage/didModify binary patches = 11f3e8b3; `XEMTL_*` env names). Our tree builds a different `NVMTLDriver` from `plugin/`. There is no source parity, Vulkan-Headers are not present locally, and swapping WindowServer's Metal driver for a different build risks a crash loop.
- **No runtime knob either:** the installed binary has no env switch for async WindowServer surface uploads (only `XEMTL_SYNC_APP_SURFACE` and similar for apps).
- **Follow-up:** either a binary patch of the installed driver's surface-in submit (make it an async submit ordered before the frame's command buffer) or a full move to our source build. Both need a dedicated task with harness testing (like text-glitch's castore.swift).

---

# (previous) 0.1.22 X10 notes

Staged only. Nothing is installed. The new behaviour is **off by default**. With X10 off, 0.1.22 behaves like 0.1.21.

## Measurements (12-16 16:44-16:50, internal panel only, 1920x1200@60, AC)

All reads were read-only and needed no sudo. Only named sysctls were read.

- **Installed stack:** core b46429e3, XeGfxDisplay 0.7.2 148625e7, XeGfxAccel **0.1.21 4a61b479** (accel-x9 is already installed and loaded, not just staged).
- **Metal:** `system_profiler` reports Metal 3 and the XeMTLDevice plugin is registered. The WindowServer cpu_resource report (16:46, 56 % CPU over 162 s) shows `CA::OGL::MetalContext` -> XeMTL -> ANV -> `i915_queue_exec`. There are **no CompositorSW or OGL software frames**, so compositing runs on the GPU.
- **GT clock:** `debug.xegfx_gt` shows SLPC on, min 1800, req 1800, max 2250. The act value jumps between 300 and 1800, which is RC6 idle sampling. There is **no 100 MHz clamp** and the GT is not stuck at its minimum. CPU EPP is 0x20 and PL1/PL2 are 1024 W (HWPFix).
- **Vblank:** XeGfxDisplay E3 is active ("vblank from i915's interrupt"), so CoreDisplay's vsync comes from the hardware IRQ with i915 timestamps. There are no flip_done timeouts and no underruns.
- **Head-4 (internal) flips:** deferred zero-copy flips, about 48 per second while a video played. Counters: `iop_xe_flips +482/10 s`, `iop_ok_h4 0` (no CPU copy), `defer_max_depth 1`, early signals 0.
- **Per-frame timeline** (`debug.nvaccel_iop_xe_tl`, 200 frames, under load):

  | step | median | p90 |
  |---|---|---|
  | composite done (pop->mark) | 0.8 ms | 2.4 ms |
  | **arm -> latch (worker waits, transaction still pending)** | **10.8 ms** | **15.0 ms** |
  | latch -> signal | 3 us | 13 us |
  | signal -> next transaction | 6.7 ms | 27 ms |
  | frame gap | 19.3 ms (52 fps) | 32.5 ms (30 fps) |

  WindowServer rotated 2 surfaces (5 and 9) plus an occasional third (92). The X8 log for head 4 reads "40-52 frames/s, use count at submit 1".
- **WindowServer CPU** (second bottleneck, userland). 17 of 34 sampled WindowServer stacks are `-[XeMTLRenderCommandEncoder setFragmentTexture:]` -> `nvmtlSurfaceIn` -> `nvmtl_vk_image_write` -> `nvmtl_loss_queue_submit` -> `anv_queue_submit` -> execbuffer ioctl. Every CPU-updated IOSurface that WindowServer samples gets its own Vulkan submit and ioctl, and 20 of the 34 samples are in kernel mode. This patch does not change that path (see Next steps).

## Root cause addressed here (proven by the timeline, fix effect not yet measured)

The head-4 flip worker signals the display-pipe transaction only after the panel has latched the new frame. `isTransactionComplete` reports busy until then. So WindowServer cannot hand over the next frame for most of every refresh (10.8 ms median out of 16.7 ms), even though the GPU finishes a composite in about 1 ms. Any frame whose WindowServer work starts late misses the vblank and the refresh is shown twice. That produces the 60 -> 30 fps steps and the uneven animation, and it is independent of GPU clock.

E2 (signal at the arming write) already exists, but it is off by default and requires 3 surfaces in rotation. With only 2 surfaces, signalling early lets WindowServer draw into the surface the panel is still scanning.

## What X10 changes (patch 44, `kexts/NVRM/accel/nvrm-accel.cpp`)

- **Early signal:** with X10 on, the head-4 worker signals the transaction right after the arming write (PLANE_SURF_1_A), not after the latch.
- **Use-count holds:** the scanned front and the frame armed but not yet latched are held "in use" with `IOSurface::increment_use_count()`. Each hold is released with `decrement_use_count()` once a later frame has latched. CoreDisplay's surface pool does not reuse a surface that is in use (Apple's documentation for IOSurfaceIsInUse and the use count; WebKit and Flutter rely on the same rule). So WindowServer draws the next frame into a third surface, which is triple buffering.
- **Arming is still serialized:** the worker still waits for each latch before it arms the next frame, exactly as in 0.1.21.
- **Reconfiguration holds:** X10 keeps E2's holds (60 s after the first compositor transaction, 10 s around a mode change, 2 s around an adapter present, and permanently off at shutdown or restart). It drops E2's "1 s after every compositor pause" hold, which would otherwise disable it for the first second of every animation that starts from an idle desktop.
- **Safety and auto-off:**
  - If WindowServer hands over the surface that is still scanned and held (it ignored the use count), that counts as a hazard. After 8 hazards X10 switches off for the boot.
  - Holds are released whenever X10 is off or held, and when the deferred path gives up.
  - The holds are touched only in the flip worker thread (thread_call, sleepable, no spinlock held). Nothing allocates under a lock, nothing runs in IRQ context, and the latch wait keeps its existing 25 ms bound.
- **Gate:** boot-arg `xegfxx10=1`, or at runtime `sudo sysctl debug.xegfxaccel_x10_on=1` (0 turns it off again immediately). The default is 0.
- **Diagnostics:** `sysctl -n debug.xegfxaccel_x10` reports frames, early signals, holds and releases, current holds, hazards, queue max depth and the last off reason. The existing timeline `debug.nvaccel_iop_xe_tl` shows `e=1` for early-signalled frames.
- **New imports:** only `__ZN9IOSurface19increment_use_countEv` and `__ZN9IOSurface19decrement_use_countEv`, both exported (T) in this machine's BootKernelExtensions.kc next to `get_use_count`, which 0.1.21 already links. No other undefined symbols changed (the build checks this).

## Build (reproducible)

`bash build-accel-x10.sh` (SDK `MacOSX15.4.sdk`, source `~/hackintosh/src/idrfix/NvGfx-idrfix`, work dir `~/hackintosh/src/ui-smooth-20261216/accel-x10-build`).

- **Gates:** every step of the extdisp-extend chain has to rebuild its known sha, ending with **0.1.21 = 4a61b479**, which is bit-identical to the installed accel. Patch 44 is then built twice and both builds must give the same sha. Warning count, undefined-symbol diff, marker strings, version 0.1.22 and codesign are also checked.
- **Result:** `accel-x10/XeGfxAccel.kext` **b08b4934**88cb023fd65b07efde6598ffe16ab1c038e50f4d5e64c402eecca38c. All sha256 values are in `SHA256SUMS`.

## Install / test / rollback (user, one change per boot)

```
sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh accel-x10   # 0.1.21 -> 0.1.22, Aux KC rebuild; X10 still off
# reboot; verify: bash install-ui-smooth.sh status  (on disk b08b4934, loaded 0.1.22, x10 off; desktop as before)
sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh on          # X10 on now, no reboot
#   test: Mission Control in/out, window drag, trackpad scrolling in Safari/Finder, Launchpad, 3-finger swipes
bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh status           # gap median should drop toward 16.7 ms, e=1 frames, hazards 0
sudo bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh off         # instant A/B back to 0.1.21 behaviour
```

To keep X10 on after a good test, add `xegfxx10=1` to the boot-args of both OC and OCXE. Boot-args are now 632 bytes, so there is room. Use the opencore-config workflow and ocvalidate.

**Rollback:** `sudo bash install-ui-smooth.sh back` puts 0.1.21 back (from `/var/db/hp-xegfx-ui-smooth`, or extdisp-extend `accel-x9`) and rebuilds the Aux KC. Remove `xegfxx10` if you added it. A quicker non-reboot rollback is `off`.

## What to look at while testing

- **Frame timeline:** `install-ui-smooth.sh status` shows the frame-gap median and p90. Expected: median about 16.7 ms and p90 well under 33 ms during Mission Control or scrolling.
- **X10 status:** `sysctl -n debug.xegfxaccel_x10` should show hazards 0, holds about equal to releases (plus at most 3 held), and queue max depth 2.
- **Surface churn:** check the `log` "X8: head 4 ... N on a new surface ID" lines. N should be 0 after the first second. A steady stream of new IDs means CoreDisplay allocates surfaces instead of reusing them (memory churn). Turn X10 off and report.
- **Quartz Debug:** if available (Additional Tools for Xcode), its FrameMeter shows fps directly.
- **WindowServer CPU:** check with `top -l 2 -o cpu`. X10 should not raise it. Most of its CPU is the XeMTL surface-in path (see below).

## Risks

- **Tearing or flicker:** if CoreDisplay does not honour the use count for display surfaces, WindowServer can draw into the surface still being scanned, which shows as a one-frame tear or flicker. Detection: the hazard counter, with automatic off after 8. Mitigation: `off`.
- **Surface churn:** if CoreDisplay reacts to the held surfaces by allocating a new surface per frame (the LG churn pattern), you get memory churn. Watch the X8 lines.
- **E2 history:** E2 once hung two CPUs during display setup and teardown (11-02 and 11-03). X10 keeps those holds and stops at shutdown. It is still new code on the display path, so enable it at runtime first, not by boot-arg.
- **Latency:** one frame more of input-to-photon latency in exchange for steady 60 fps. That is the normal triple-buffering trade.

## Proven vs speculative

- **Proven:** the latch-gated signal (10.8 ms median wait per frame under load, 2 surfaces, 30-60 fps gaps); GPU compositing is real Metal; there is no GT clamp; hardware vblank is in use; the XeMTL surface-in submits dominate WindowServer CPU; 0.1.22 builds reproducibly on a bit-exact rebuild of the installed 0.1.21.
- **Speculative until tested:**
  - The size of the fps gain.
  - That CoreDisplay picks a third surface rather than waiting. It already keeps a third surface (id 92) in its pool, and the X8 notes show it allocates when surfaces are in use.

## Next steps (not in this build)

1. **XeMTL `nvmtlSurfaceIn`** (`plugin/NVMTLObjects.m`, `nvmtl_vk_image_write`): batch CPU-surface uploads into the frame's own command buffer, or use the existing host-import path (`nvmtl_surface_host_xfer`, refused or slow here?), instead of one queue submit and ioctl per bound texture. That is about 50 % of WindowServer CPU. It is userland only, but the installed XeMTLDriver is binary-patched (11f3e8b3), so check source parity first.
2. Linux-style flip boost (i915 `intel_display_rps_boost_after_vblank`): XeGfxAccel already has §37.29 late-frame boost and min 1800 MHz, so it is not needed while the floor is pinned.

## Sources

- Apple IOSurface use count / IsInUse: https://developer.apple.com/documentation/iosurface/iosurfaceisinuse(_:) and https://developer.apple.com/documentation/iosurface/iosurfacegetusecount(_:)
- Pools do not recycle in-use surfaces: https://developer.apple.com/forums/thread/694939
- CA marks IOSurfaces in use at commit (WebKit): https://bugs.webkit.org/show_bug.cgi?id=260374
- Flutter checks IOSurfaceIsInUse before reuse: https://flutter.googlesource.com/mirrors/engine/+/c81730e2baa17ee586eab6992ffc0628d88a424f%5E%21/
- i915 flip boost after a missed vblank: https://lore.kernel.org/all/20170822170204.GJ4914@intel.com/t/ and https://sources.debian.org/src/linux/6.12.8-1/drivers/gpu/drm/i915/display/intel_display_rps.c
- No upstream macOS support for Xe-LPG (Meteor Lake / Arrow Lake): https://github.com/b00t0x/WhateverXe/wiki and https://dortania.github.io/GPU-Buyers-Guide/modern-gpus/intel-gpu.html. Possibly related project, coverage unverified: https://github.com/ctytech/arcxe/releases

## Capture 20261216-190857 analysis (0.1.24, X11+X12, 2 min after boot, load avg ~20, CPU ~98 C)

- **Our pipeline is no longer the limiter.**
  - queued->pop is 4 us; the copy averages 0.78 ms; 408 frames were copied ahead; 0 latch fails.
  - WindowServer submits at a fixed phase **7-10 ms after a vblank** (128 of 199 frames), which means it is vsync-locked at 60 Hz.
  - Gaps are whole multiples of 16.7 ms (latch->next: 0 x76, -1 x55, >=1 x68). That pattern is skipped vsyncs, not a 30 Hz clock or wrong timestamps.
- **WindowServer main thread** (3973 x 1 ms samples): 70 % idle in `mach_msg` (CGXRunOneServicesPass); 24 % in `update_display_callback`. Inside the update:
  - `nvmtlSurfaceIn -> nvmtl_vk_image_write` (synchronous upload, including the execbuf ioctl and the fence wait): about 132 samples (14 % of update time).
  - `CoreDisplay RunFullDisplayPipe -> -[XeMTLCommandBuffer commitAndWaitUntilSubmitted/waitUntilScheduled]`: about 86 samples (9 %).
  - CA rendering itself makes up the rest.
- **Render-server thread:** `CA::Render::Fence::btimeout_callback -> resolve_batches -> __psynch_cvwait` (142 samples). WindowServer waits on fences from apps' transactions, so the apps commit late. Safari, Chrome, fileproviderd and mds_stores were all busy right after boot.
- **Other WindowServer threads:** `libxemtl_translate` (SPIR-V translation) used about 760 samples on 2 threads. That is the shader cache warming after boot. The main thread was not blocked on it.
- **GT clock:** act 550-1950 MHz at req and min 2250 while the CPU sat at 98 C, which points to a power or thermal limit after boot.
- **Conclusion:** the skipped vsyncs come from late content: apps' commits and WindowServer's synchronous surface uploads, under post-boot load. ws-async-on targets the upload part (about 14 % of update time). Re-capture when the machine is cool and idle (more than 10 min after boot) before judging, because this capture is polluted by boot work.
