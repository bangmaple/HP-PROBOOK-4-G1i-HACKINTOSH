XeGfx core 80b938d5 = 8d7fc44f (NvGfx-combined 4ba525a) + embedded i915/mtl_dmc.bin (display DMC firmware). Nothing else.
Build: SDKROOT=.../MacOSX15.4.sdk XEGFX_FW=<dir with fw/mtl_guc_70.bin, LICENSE.i915, linux-firmware i915 huc/gsc/dmc>
       XEGFX_FW_EXTRA=mtl_dmc.bin bash tools/link.sh   (without XEGFX_FW_EXTRA the same command reproduces 8d7fc44f)
Why: boot log "Failed to load DMC firmware i915/mtl_dmc.bin (-2). Disabling runtime power management."; package never
     below PC2 (idle ~9 W) - DC states / runtime PM need DMC; lid sleep (S0ix) needs deep package states.
Install (after the GT1 retry boot, which checks for 8d7fc44f): copy this XeGfx.kext over video-system/core/XeGfx.kext,
     then sudo bash ../../install-video-system.sh core (saves the current core, rebuilds the Aux KC), reboot.
Check: no "Failed to load DMC" line; iorloop shows PC6/PC8/PC10 > 0; display stays up after idle/lid.
Risk: new display power states on the XeGfx display path (black screen / flicker). Rollback: install-video-system.sh --off,
     or restore core-prev.
