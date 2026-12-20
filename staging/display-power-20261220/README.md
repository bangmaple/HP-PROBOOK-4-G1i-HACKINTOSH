# gpu-core19 (2026-12-20): DMC firmware embedded, PSR runtime gate (patch 68, XeGfx 0.0.53)

Staged only, nothing installed. `core19/XeGfx.kext` = core18c 0c2dcfcb + `68-xegfx-core19.patch` (5 files).
sha256 of the binary: **6e6b31a6570b7ff7de83da4b15e982f09d829f38d1feace062acc6199a8c29d2** (two builds equal; gate: core18c rebuilt = 0c2dcfcb; `build-core19.out`).

## Item 1: DMC never loads (root cause PROVEN from source + boot log; the fix is UNTESTED on this hardware)
- Log, every boot: `xegfx: could not load firmware image mtl_dmc.bin, error 60` (also `i915_mtl_dmc.bin`, `i915_mtl_dmc_bin` x2; 60 = ETIMEDOUT after 2 s each), then
  `drmn0: [drm] Failed to load DMC firmware i915/mtl_dmc.bin (-2). Disabling runtime power management.`
- Mechanism: `firmware_get_flags` (`shim/src/fbsd/xg_misc.c:1385`) -> `xg_misc_fw_request` (`shim/src/xnu/xg_misc.cpp`) serves only images in the table `xg_fw_embedded`
  (linked by `tools/link.sh`), otherwise `OSKextRequestResource`, which never answers for an Aux-KC kext at boot (N-228). `link.sh` listed only GuC/HuC/GSC
  (`XEGFX_FW_EXTRA` was never set) and `tools/fullbuild.sh` never copied the DMC; the installed kext has no `mtl_dmc.bin` in Resources.
- Right blob: display version 14.0 (Meteor Lake display, the ARL-H iGPU) -> `dmc_firmware_default` -> `i915/mtl_dmc.bin`, the name in the log. `linux-firmware/i915/mtl_dmc.bin`
  (52712 B, sha256 1b3b8261...e0db) is a v2 package, 5 entries (dmc_id 0..4), all stepping `*`/`*` (wildcard, matches any stepping), main fw 2.3. Parsed offline only.
- Fix: `link.sh` embeds `mtl_dmc.bin` by default (also copied to Resources); `fullbuild.sh` supplies it. The base tree is still reproducible (0c2dcfcb gate).
  The three 2 s waits at boot disappear too.
- Kill switch: NVRAM `xegfx-disp-nodmc=1` makes the shim answer ENOENT for `mtl_dmc.bin` (back to core18c behaviour, no reinstall).
- Not changed: `enable_dc` (default -1 -> max DC for display 14 = DC3CO+DC6; DC3CO is PSR2-only), FBC (off, extended-display bug stays).
- NOT proven: DMC load itself on ARL-H, DC5/DC6 entry/exit with the accel writing PLANE_SURF directly (no power-domain get), `intel_dmc_resume` after S3 (never ran here).
  Expected effect is small while the panel scans at 60 Hz with PSR off: DC5/6 need the pipe off or PSR active. It helps at display-off and with PSR.

## Item 2: PSR forced off (reason known from code, not a recorded bug)
- `xg_kext.cpp` (env string at `kms >= 2`): `compat.linuxkpi.i915_enable_psr=0`, comment: "the accel writes PLANE_SURF itself and DMC is missing (§30.6)". No git history,
  no flicker/hang entry in HP-NOTES. The accel flips by writing `PLANE_SURF_1_A` (`xg_display_x3_flip`, `xg_x3_write_surf_locked`), bypassing i915 frontbuffer tracking
  (`intel_psr_invalidate/flush`), so i915 never learns the screen changed. Two causes: missing DMC (now addressed) and the bypass (NOT fixed).
- Safe re-enable is NOT provable offline: nothing shows that a PLANE_SURF write (or GPU blit) exits PSR on this panel; PSR2 selective fetch registers are never programmed by the accel.
  PSR1 might self-exit on a surface write (hardware-level, unproven); PSR2 is likely wrong. Hence: default stays 0.
- Gate (default off): NVRAM `xegfx-disp-psr` (absent/0 = off, 1 = PSR1, 2 = PSR2 allowed) seeds `enable_psr` for the boot modeset;
  `sysctl debug.xegfx_psr` (RW, 0..2) writes `display->params.enable_psr`, which i915 reads only in `intel_psr_compute_config`, i.e. it applies at the NEXT modeset
  (a K3 mode change). Nothing forces a modeset. PSR is also off with the joiner or VRR (upstream logic).
- Test order if you try it: DMC first (one boot). Only then `sudo nvram xegfx-disp-psr=%01%00%00%00` (PSR1), reboot, look for a frozen/stale panel or `Failed ... psr` lines;
  `sudo nvram -d xegfx-disp-psr` reverts. FBC stays off.

## Checks run (`build-core19.sh`)
- Undefined symbols identical to core18c (463, all KPI-exported: link check ok, kpi check ok (463 symbols), shadow check ok (5519 defined)); no `rendezvous`/`mp_cpus_call` imports; `codesign -v` ok; CFBundleVersion 0.0.53.
- Markers in the binary: `core19 gpu-display-power-20261220`, `xegfx-disp-psr`, `xegfx-disp-nodmc`, `xegfx_psr`, `mtl_dmc.bin`; Resources has `mtl_dmc.bin`.
- Installer: `voodoo_ok` returned ok on the live Aux KC (VoodooHDA 3.7.5d1). Not run: the installer itself (no sudo).

## Expected watts (estimates, NOT measured)
- DMC only: about 0 W with the panel on; a few hundred mW at display sleep / enables DC states and runtime-PM paths. PSR1 on a 60 Hz idle eDP: roughly 0.5-1.5 W (literature for Linux), only if the accel is PSR-safe.
  The 1-3 W of the audit assumes PSR2 + DC6 + FBC; we only target the first two and PSR stays off by default, so expect ~0 W until PSR is tried.

## Risk
- Medium: first-ever DMC on this port (black screen/flicker at boot, at display sleep, or after S3 are the failure modes). One change per boot; DMC first. Kill switch NVRAM `xegfx-disp-nodmc=1`, full rollback below.

## Install (user; one change, one reboot)
```
U=~/hackintosh/usb/display-power-20261220
sudo bash $U/install-core19.sh install    # accepts only installed core18c 0c2dcfcb; backup /var/db/hp-gpu-core19; Aux KC built in /private/tmp, VoodooHDA 3.7.5d1 checked, then copied over the live one
# reboot
bash $U/install-core19.sh status          # no sudo
log show --last 10m --predicate 'process=="kernel" AND eventMessage CONTAINS "DMC"'   # expect "Finished loading DMC firmware i915/mtl_dmc.bin (v2.3)", no "Failed to load DMC"
```
## Rollback
```
sudo bash $U/install-core19.sh rollback   # restores core18c 0c2dcfcb from /var/db/hp-gpu-core19, rebuilds the Aux KC (same VoodooHDA check); reboot
sudo nvram -d xegfx-disp-nodmc xegfx-disp-psr   # only if you set them
```
Rebuild: `bash $U/build-core19.sh` (needs ~/hackintosh/src/gpu-core18c/tree18c-build; T= to choose the output dir).
