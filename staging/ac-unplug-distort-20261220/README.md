# ac-unplug-distort-20261220: about 2 s of screen distortion after unplugging AC (with X13 installed)

Status: staged only. Nothing is installed and nothing has been tested on hardware.

## Is this the 12-17 bug coming back?

Partly. ac-unplug-20261217 found the first way an unfinished frame reached the panel. Its fix is X13 in XeGfxAccel 0.1.25 (399a4ca5, installed now): the flip waits up to 1000 ms for its own composite, not 200 ms.

The 12-20 01:28:02 unplug (evidence/kernel-012758-012812.txt) shows two more ways that X13 does not cover. This is not a regression from core13-18 or XeMTL v3: the display path is still XeGfxAccel and the log shows no modeset, PSR, DRRS, cdclk, QGV or underrun event.

## Evidence (unplug 2026-12-20 01:28:02.549, `PMRD ... ac 0`)

| time | event |
|---|---|
| 02.359 | A composite starts that finishes 293 ms later. The GPU slows down **before** macOS sees the unplug (the same as on 12-17). |
| 02.65 - 06.00 | Every composite takes 200-336 ms (X13 "composite finished after 292789 / 279877 / 335756 / 282638 / 202047 us -- armed complete"). Normally a composite takes a few ms. This is about 3.5 s at about 3 frames/s. |
| 02.653, 04.417 | IOAccelerator family: `IOAccelDisplayPipeTransaction time out after 300ms` (it logs only: the transaction IDs keep advancing one per armed frame). |
| 03.819, 05.469 | `iop: GPU not idle after 0 us -- arming anyway`. These are X13 expiries: surface 21's composite took more than 1000 ms. Its late completion is logged 296 ms and 298 ms later. **Mechanism A** |
| 04.217 (logged 04.499), 05.896 (logged 06.003) | `surface 284/286: its composite finished 281695 / 107550 us after the flip stopped waiting` with **no** "arming anyway" line. A 100 ms wait gave up and dropped the mark. **Mechanism B** |
| 03.224 - 05.273 | XeGfx `Asynchronous wait on fence ... timed out` (WindowServer fences). This is the same GPU stall. |
| 05 / 12 / 16 s | The CoreMonitor helper 1.1.1 defers the GT floor change (2250 -> 1800 only at 01:28:16). It does not act inside the stall. |

The same counters move without any unplug. Three minutes after this boot (on AC), `debug.xegfxaccel_x13` already showed "expired 1, longest wait 1001156 us" and `debug.nvaccel_iop_xe_po` showed "timed out 1".

### Mechanism B, the new root cause (proven from source and log)

In XeGfxAccel, `nvSurfWaitReady()` waits at most 100 ms (`kSurfGpuWaitMs`) and calls `nvSurfWaitReadyEx(..., final=true)`. When that wait times out, **it erases the frame's pending mark**. It is called by:

- the CPU-lock page-off (`nvXePoControl` -> `nvXePoPageoff`, "lock");
- `NVResource::pageoff`;
- **the flip's own page-off, `nvXePoBeforeScan(..., "flip")`**. In `nvAccelXeFlipArm` this runs *before* X13's composite wait. (The X11 path runs it after, which is correct.)
- the copy paths (iop CPU copy, X3 external copy) and the NVIDIA async flip.

During the unplug stall a composite takes 200-330 ms, so every one of these waits gives up at 100 ms. Then:

1. The page-off copies the GPU's private copy of the surface into its pages while the composite is still drawing into it. The cache was marked "not current" first, so these half-drawn pages **stay** until the surface is drawn again. That can be seconds for a window that does not redraw.
2. The mark is gone, so the flip's X13 wait right after it finds nothing pending and arms the frame at once. X13 never sees the frame. Its counters and its auto-off stay blind.

### Mechanism A (proven; already known, not changed)

A composite that takes more than X13's 1000 ms is still armed after 1000 ms. That is X13's documented trade-off. Not arming would leave the panel on the previous WindowServer surface, which WindowServer reuses once the transaction completes: the same distortion.

### The trigger (proven earlier, not removable from macOS)

The GPU throughput falls by about 20-50x for about 3.5 s, starting before the OS sees the unplug. ac-unplug-20261217 and its unplug recorder showed PROCHOT# asserted 101-350 ms after the AC notify (BD PROCHOT hardware-locked on, and 0x1FC writes fail) and EDP/PL4 limiting from 0 to 2.85 s.

**Expected, not measured this time:** the GT runs near RPn while PROCHOT is asserted. capture-unplug.sh records gt_act/PROCHOT at 4 Hz and would prove it.

## Fix: XeGfxAccel 0.1.26 "X14" (patches/48, on 0.1.25 399a4ca5)

- `nvSurfWaitReady()` (100 ms) is now **non-final**: when it gives up, it keeps the mark. Its callers already handle `false`: the copy paths keep the previous picture, and X3 skips the frame.
- New `nvSurfWaitComplete()`: the same wait, bounded by X13's cap `nvXeMarkCapUs()` (1000 ms; mark_ms 200 ms if X13 is off). It is final, so a stale mark is still dropped once. Both page-offs (CPU lock, `NVResource::pageoff`) use it: pages are copied only from a finished composite, as an IOSurface lock does on Apple's drivers.
- In `nvAccelXeFlipArm`, `nvXePoBeforeScan(…, "flip")` moves to **after** the composite wait, just before the arming write (the order the X11 path already uses). Nothing in between reads the pages' content. The layout comes from the commit, and the GGTT map needs only physical pages. So X13 alone decides, and counts, when a frame is armed.

What it does not do: it does not shorten the firmware stall, and it does not change mechanism A. During the stall the panel holds the last finished frame and updates at about 3 frames/s for about 3.5 s, instead of showing half-drawn content. Waits stay bounded (1 s at most). No new locks are added. Nothing sleeps with a spinlock held or preemption off: the changed waits are the same IOLockSleepDeadline waits as before, called from the same threads that already slept in them. There is no cross-CPU call.

## Build (reproducible)

`bash build-accel-x14.sh` (works in ~/hackintosh/src/ac-unplug-distort-20261220/x14-build):

- It rebuilds 0.1.12 -> 0.1.25 bit-exact. **0.1.25 = 399a4ca5 = the installed /Library/Extensions/XeGfxAccel.kext** (gate).
- It then applies patch 48 and builds twice: `9675c8b5279d0f71a1cc73161045503cf8124ab673b3898ab108e3e6ffaba340` both times.
- Warnings stay at 41 -> 41, and the undefined symbols are unchanged.

## Install (user, one change, one reboot)

1. `bash install-accel-x14.sh status` shows the disk copy `399a4ca5` (0.1.25).
2. `sudo bash install-accel-x14.sh install`. This checks SHA256SUMS, saves 0.1.25 to /var/db/hp-xegfx-ui-smooth, copies the new kext, and rebuilds the Aux KC.
3. Reboot.
4. `bash install-accel-x14.sh status` should show 0.1.26 loaded and `X13 on: bound 1000 ms`.

## Verify (needs one real unplug)

1. On AC, with something animating (video or scrolling), run `zsh capture-unplug.sh 14 x14`. Unplug when it beeps, then plug back in after about 10 s.
2. Expected in `capture-*/kernel.txt`:
   - Every `composite finished ... after the flip stopped waiting` line comes 1000 ms or more after its wait started, and is paired with an "arming anyway" line (mechanism A only).
   - No such line without an "arming anyway" line.
   - `page-off: ... TIMED OUT` appears only after about 1 s.
3. On screen: a short freeze or slow updates on the last good frame, no torn or half-drawn content.
4. If an X13 expiry still shows distortion (a composite longer than 1 s), the bound can be raised to its 2000 ms maximum with boot-arg `xegfxx13=2000`. Check the 1023-byte boot-args limit first.

## Rollback

Run `sudo bash install-accel-x14.sh back`, then reboot. This puts 0.1.25 399a4ca5 back, from the saved copy or from ac-unplug-20261217/accel/accel-x13.

## Risks

- A CPU lock on a surface whose composite is in flight now waits up to 1 s, not 100 ms, while the GPU is stalled. This is the IOSurface lock semantic (Apple waits for completion). WindowServer's watchdog is tens of seconds.
- The same 1 s bound applies to the other page-off callers: the non-deferred iop present path (WindowServer's display thread, used only when the deferred flip is unavailable) and the X3 external copy. Before, those copied half-drawn pages after 100 ms.
- A mark that is never released (plugin bug) now costs one 1 s wait on the next page-off of that surface, not 100 ms. Then it is dropped, as before.
- Not tested on hardware. `IOAccelDisplayPipeTransaction time out after 300ms` is read as log-only, from the transaction IDs advancing in step with the arms. The IOAcceleratorFamily2 binary was not disassembled.
