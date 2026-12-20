# hotplug-bootlogo-20261219: internal panel shows the Apple boot logo while an external monitor is plugged

Nothing is installed. There is no binary in this kit: the last link of the root cause is not proven, and the rules
say root-cause fixes only. This kit has the evidence, a read-only capture script (one plug fixes the open question), and
a workaround you can use now.

Stack this applies to: XeGfx core17 e280bd2b (0.0.49), XeGfxDisplay 0.7.5 a2df8e78, XeGfxAccel 0.1.25 399a4ca5
(installed binaries checked by sha256).

## What happens (PROVEN from the kernel log of the 18:18:40 HDMI plug, evidence/)

1. 18:18:40.210 pipe B (DELL, HDMI-A-1) comes up. Pipe A is not disturbed: J1 reads `PLANE_SURF A 0x86280000`, an accel
   flip slot, so the desktop is still on the panel. The patch-27 (X3p) restore was not needed.
2. 18:18:41.040 WindowServer loads its saved layout for "internal + DELL" (`/Library/Preferences/com.apple.windowserver.plist`,
   DisplayAnyUserSets: internal `Resolution 1`, 1920x1200, extended, not mirrored). It switches the internal from
   HiDPI 3840x2400 to 1x 1920x1200. XeGfxDisplay `setDesktop()` calls the core's A1 `xg_kms_set_plane()`. That is a
   plane-only i915 commit with the core's placeholder framebuffer (gXgKmsObj, GGTT 0x17cb000) on the primary plane.
   Right after it J1 reads `PLANE_SURF A 0x17cb000`.
3. The placeholder holds the Apple logo. At every boot the fastboot copy fills it from the firmware console
   (`kms: fastboot copy: console 1920x1200 rowbytes 7680 -> placeholder pitch 7680`, xegfxfastboot bit 1). That is why
   the panel shows the boot logo, not black and not a stale desktop.
4. For the 16 s the DELL stayed plugged in, no head-4 frame reached the panel. At the unplug (18:18:57.406) J1 still
   reads `PLANE_SURF A 0x17cb000`, and the X3p restore in the pipe-B-off commit logged nothing. That restore runs only
   when the register held something other than the placeholder before the commit. So the plane held the placeholder for
   the whole time.
5. 18:18:59 WindowServer goes back to HiDPI 3840x2400. After the A1 setPlane and a Tile4 layout commit, accel flips land
   again (J1 at 18:34: `A 0x86280000`). That is why unplugging brings the desktop back.

Before HiDPI, the internal stayed at 1x when the DELL was plugged, so A1 never ran on a plug. That is why it worked on
12-16. Patch 27 covers pipe-B commits only. It does not cover the A1 setPlane commit, and should not: a frame of the old
size cannot be put back after a resize.

## What is NOT proven yet

Why the accel's head-4 flips did not land at 1x while pipe B was live. At boot, the same 1x 1920x1200 desktop flips
normally (J1 gen 3-8 at 22:40:39-43 show flip slots 0x889a8000/0x86280000/0x8b0d0000 before the 3840x2400 switch). The
following are ruled out by code reading plus logs:
- a permanent flip shutdown (gXeFlipUncertain / latch timeout): flips worked again right after the unplug;
- an XeGfxFbReady drop: XeGfxDisplay never clears it;
- stride, slot-size, CCS or Tile4 refusals: none of their log lines appear.

These candidates are left, and the capture tells them apart:
- (a) WindowServer sends no head-4 transactions: `xegfxaccel_pipe_perform` stays flat.
- (b) head-4 frames take the copy path. The K9 geometry check fails, the frame is copied into the adapter's M3d buffer,
  and nothing points PLANE_SURF A at it: `iop_ok_h4` rises.
- (c) frames are queued but dropped (flip-generation change or X13/X11): `iop_xe_defer_dropped` rises, or the X11/X13
  counters move.
- (d) the internal's pipe resolves to head 5 or 6, so frames go to pipe B and are refused for size: the head-5 `refused`
  count in `xegfxaccel_x3` rises.

The fix then goes into XeGfxAccel (a, b, c, d), or into XeGfxDisplay if (b) means the adapter must present its own buffer
after setDesktop. It needs no XeGfx kernel change, so it does not touch core18.

## Capture (no sudo, read-only, about 2 minutes)

    bash ~/hackintosh/usb/hotplug-bootlogo-20261219/capture-hotplug.sh

Wait for READY, then do the printed steps:
- A (optional): set the internal to 1x 1920x1200 with no external connected. This tests whether 1x alone breaks.
- B: plug the monitor in.
- C: unplug it.
- D: press Ctrl-C.

It writes `capture-<time>/`: `counters.tsv` every 250 ms, `kernel.log`, and before/after snapshots with the flip
timeline, X3/X11/X13 state and the framebuffer properties. It never writes a register or a sysctl, and never reads
debug.arlhwp.

## Workaround now (expected, not tested)

Plug the monitor in. On the external screen open System Settings > Displays, select the built-in display and choose
your usual HiDPI "looks like 1920 x 1200" (Default). WindowServer saves that for the "internal + DELL" set, so later
plugs no longer switch the internal to 1x, and A1 never runs. Undo: pick 1920x1200 1x again.

## Files
- capture-hotplug.sh: read-only capture.
- evidence/kernel-hotplug-20261219-1818.log: the plug and unplug, kernel log.
- evidence/j1-plane-surf-a-20261219.log: every J1 PLANE_SURF A read-back since 12-19 05:49.

## Other framebuffer items (audit, 12-19; nothing changed)
| Item | Status | Next |
|---|---|---|
| Boot logo on internal with external plugged | this kit, cause proven up to the accel step | capture, then accel/Display fix |
| HiDPI 3840x2400 = 4x composite load | open by design; Tile4 internal scanout (2.1-2.4x faster composite) and X11/X12 already in | none cheap |
| Externals scanned linear only (no Tile4); LG 4K60 about 40 fps | open | private tiled image per surface (gpu4k-core-E1 / accel-E1, 2-4 days, not built) |
| Cold hotplug (boot without monitor) | works: X6 path set up pipe B at the 18:18 plug | - |
| Rotation on externals | works (user, 12-16) | - |
| macOS "Mirror Displays" | not tested on the current stack (only the old X1 HDMI mirror gate) | test after the hotplug fix |
| Sleep with external connected | not tested since core9 / Display 0.7.5 (S1 head-5 sleep gate exists) | test |
| LG DP audio | missing pin sense on 12-16; not re-checked after VoodooHDA x3l | check |
| Internal brightness / sleep-dark | works (B1/B3) | - |
| FBC on externals | handled: the accel rewrites PLANE_SURF per copy/flip (dm_state fbc=3) | - |
