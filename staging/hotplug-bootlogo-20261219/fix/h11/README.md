# H11: scaled "looks like" sizes on the rotated Dell U2419HC

Staged only. Nothing installed. XeGfxDisplay 0.7.13 (H10 f0703188 + H4 scaled acceptance) and XeGfxAccel 0.1.29 (x15b 5308a517 + scaled rotated copy), installed together in ONE boot.

## Root cause / design
- H10 offers rotated sizes only if they equal a monitor raster swapped (1080x1920 ...). Scanout is 1:1, accel only rotates, the monitor does any scaling. The unrotated Dell lists ~14 EDID rasters; rotated got fewer.
- H4 accepted any scaled rotated size, but accel `nvX3CopyOne` (nvrm-accel.cpp, CPU copy into the scanout kva from `xgGetScanoutInfo`; no blit engine or shader) logged "fits neither ... not shown" for a frame that is not the raster, so the picture froze. Hence it was held back.
- Hardware pipe scaler: rejected. XeGfxDisplay has no display MMIO; the X3 KAPI (XeGfxExtDisplay.h) has no scaler or plane hook; pipe B state belongs to XeGfx core (0.0.52, not in the swap set). Accel has display MMIO but PS_CTRL/PIPESRC latching with the core re-applying state is unverified. Future work if wanted: PS_CTRL_1_B 0x68980, PS_WIN_POS 0x68970, PS_WIN_SZ 0x68974, PIPESRC_B 0x6101C.
- So scaling is a CPU rotate+scale in accel (the copy was already CPU). Cost: one pass over the frame, bilinear (SWAR 2-tap per axis, per-destination tables), same order as the existing 64x64-blocked transpose. Aspect kept, black bars.
- Display side (XeGfxExtDisplay.cpp): `rotTimingOk` still prefers an exact swapped raster (1:1, monitor scales, no accel scaling); only when that fails, `hotplugH11Scaled()` accepts the scaled size (rotated, w>=640, h>=400, fits the raster, w%16==0). `getPixelInformation` reports the scaled logical size for those modes. `xgGetScanoutInfo.reserved` carries bit0 = scaled, bits 8..19 logical width, bits 20..31 logical height (bits 4..7 stay the rotation, so old accel ignores the new bits).
- Accel (nvrm-accel.cpp, "X15c"): frame == logical size -> rotate+scale; frame == swapped logical size (WindowServer pre-rotated) -> scale only; else the old "fits neither" log. Scaled frames never use the zero-copy flip.
- IOGraphicsLib (IOFBInstallScaledModes) rotated modes and the Default-flag mode H10 added are unchanged.

## Sysctls (both default ON; each path is complete)
- `debug.xegfxdisplay_rot_scaled` 1/0: offer scaled rotated sizes (re-rotate after changing).
- `debug.xegfxaccel_x3scale` 1 bilinear, 2 nearest, 0 off (0 = old behavior, scaled frames not shown).
- Counter: `debug.xegfxaccel_x3` text, "scaled" count.

## Evidence
- Reproducible: unmodified h10 tree rebuilds to f0703188 (== installed); unmodified accel tree + codesign rebuilds to 5308a517 (== installed). H11 builds twice give identical shas.
- `nm -u` of both new binaries is identical to the installed ones (no new imports, KPI only); 0 mp_rendezvous / mp_cpus_call; markers present (`hotplug-h11`, `xegfxdisplay_rot_scaled`, `X15c hotplug-h11 scaled rotated copy`, `xegfxaccel_x3scale`); plutil OK; codesign -v OK; `kmutil print-diagnostics -p Dependencies` OK for both (only "Bad code signature" from non-root staging copy, as for earlier stages).
- Userland test of the scaling kernel (small images, ASAN+UBSAN, no load): identity scale equals the old rotation exactly for 0/90/180/270; constant colour fits with exact bars; odd sizes no OOB. Source: ~/hackintosh/src/h11-rotscale/test.
- Proven: build, symbols, kernel math. NOT proven (needs your boot): visual result on the Dell, frame cost on this CPU, WindowServer pre-rotation path with scaled sizes.

## SHA256 (see SHA256SUMS)
- XeGfxDisplay 0.7.13 binary 41c3437b6bfde1dd54a1eb8c0e56ac70e11ad55b209ca5c820ac12c5864d4b26
- XeGfxAccel 0.1.29 binary 28be179c0b015712dd79a2e241d3fcccc11754cfa93649e4c1a46ef1bcc783cb
- Sources: ~/hackintosh/src/h11-rotscale/{disp-h11,accel-tree}; patches/ vs h10 and vs x15b tree.

## Install (one change per boot: this is the one change)
    cd ~/hackintosh/usb/hotplug-bootlogo-20261219/fix/h11
    bash install.sh status
    sudo bash install.sh install     # refuses unless display f0703188 and accel 5308a517; saves both; rebuilds Aux KC only
    # reboot; Aux KC is only replaced if the new one still has XeGfx 0.0.52, VoodooHDA 3.7.5d1, Display 0.7.13, Accel 0.1.29
## Verify after reboot
    kmutil showloaded | grep -E 'XeGfxDisplay|XeGfxAccel'      # 0.7.13 / 0.1.29
    sysctl debug.xegfxdisplay_rot_scaled debug.xegfxaccel_x3scale
    log show --last 5m --predicate 'eventMessage CONTAINS "hotplug-h11" OR eventMessage CONTAINS "X15c"'
Rotate the Dell 90, open System Settings > Displays > Scaled: expect the same "looks like" list as unrotated (1920x1080 -> e.g. 1440x810-style sizes where width%16==0). Picking one must show a scaled, not frozen, picture; accel log must not print "does not match the scaled desktop". Watch the 1 Hz CPU of the WindowServer/kernel_task only by eye, no load tests.
## Rollback
    sudo bash rollback.sh      # restores f0703188 + 5308a517, rebuilds Aux KC (same KC checks), reboot
If the picture is wrong but boot works: `sudo sysctl debug.xegfxaccel_x3scale=0` and `debug.xegfxdisplay_rot_scaled=0`, re-rotate.
## Risks
- CPU scaled copy on every frame at up to 1920x1080 on the integrated CPU: possible lag; fallback sysctl above.
- Sizes offered are width%16==0 only; others stay hidden (as in H4).
- Display 0.7.13 with old accel 0.1.28 would freeze on a scaled pick; install both together (the installer does).
