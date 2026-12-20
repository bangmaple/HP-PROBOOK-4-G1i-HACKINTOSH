# *** 0.1.27 (8941e0a5, accel-x15/) IS BROKEN: kernel panic at WindowServer start. DO NOT INSTALL. Use x15b/ (0.1.28) after rollback. ***

# gpu-warn-20261220: XeGfxAccel 0.1.27 (marker accelwarn-20261220), STAGED ONLY

Built twice from ~/hackintosh/src/gpu-warn-20261220/accel/tree (X14 tree + patches/accelwarn-20261220.diff): both 8941e0a5 (reproducible).
Unmodified tree rebuild == 9675c8b5 (gate OK). nm -u differs from X14 only by +IOAccelResource2::unlock_vidmem(task*) (exported by IOAcceleratorFamily2). kmutil print-diagnostics -p: Dependencies OK; only ownership errors (non-root build tree).

Install (needs your sudo, then reboot): `sudo bash install.sh`; undo: `sudo bash rollback.sh`; check: `bash install-accel-x15.sh status`.
Refuses unless the installed accel is 9675c8b5 (or 8941e0a5); backs up to /var/db/hp-xegfx-ui-smooth; rebuilds the Aux KC. config.plist/OCBOOT untouched (no ocvalidate needed). XeGfx core / XeMTL untouched.

## Warnings
1. set_id_mode "bad bits": stock IOAccelLegacySurface::set_id_mode (KC 0x14b78faa) returns kIOReturnBadArgument if mode & 0xff8073c0.
   WindowServer's 8192x4320 offline surface at display setup sends such a mode; the mode was never logged. The patch only LOGS it
   (NVSurface::set_id_mode, first 8 calls, "accelwarn-20261220") then forwards unchanged, so the exact bits get proven at next boot. No behaviour change.
   Warning not removed; root-cause bit unproven (suspect kIOAccelSurfaceModeSurface2 0x4000, which IOAccelSurfaceMTL allows).
2. IOAccelResource2::free "still locked by kernel": stock free() warns when the kernel_task map (+0x178, made by lock_vidmem) is still held.
   Patch: NVResource::free() calls unlock_vidmem(kernel_task) first when +0x178 != 0 (counter debug.nvaccel_res_kunlock). Removes the leak path; UNTESTED live.
2b. (0.1.27 free() fix withdrawn, see x15b/README.md; warning not fixed, not root-caused)
3. /dev/dri sandbox denials: see report; no code change (probe by many clients via our libdrm shim, they fall back).
4. display_change_handler event 90-93: stock IOAccelDisplayPipe lines (~1us), normal.
