# upstream-xegfx-20261220: merge review of xe-2.6.2 (10-24..10-30) + WTLIntelGfx 78db6fc..137618a

**Result: nothing to install.** Every candidate is skip (or already fixed in our tree). No source was changed, so there
is no core19 / accel 0.1.27 / display 0.7.6. Installed core18b 0.0.51 03f3e350, accel 0.1.26 9675c8b5, display 0.7.5
a2df8e78 stay as they are. Staged only; nothing installed, nothing written to OCBOOT, no sudo, no load tests.

## Gate (task 1): PASSED, see evidence/gate.txt
Rebuilt the current trees in a copy (`src/upstream-xegfx-20261220/gate-*`, `taskpolicy -b nice -n 20`) and compared with
/Library/Extensions (read only):
- core18b: tools/fullbuild.sh on tree18b-build = 03f3e350bd74...11fc0 = installed. link/kpi(463)/shadow(5515) checks ok,
  undefined symbols identical to the installed binary.
- accel X14: build_nvaccel.sh xegfxaccel on x14-build tree = 9675c8b5279d...a340 = installed.
- display 0.7.5: build-xegfxdisplay.sh on sleep-blank tree = a2df8e7857ba...781c = installed.
- No mp_rendezvous / mp_cpus_call import in the three installed binaries (nm -u).
- `kmutil print-diagnostics -p /Library/Extensions/XeGfx.kext`: "Bad code signature" (ad-hoc, true of the installed
  kext too), dependencies OK. Not a regression.

## Verdict table (task 2)
Real upstream delta: xe-2.6.2 5a19a73f..2b9e3b22 and WTLIntelGfx 78db6fc..137618a (83 commits; the rest of the 127 is NVIDIA).
Upstream patches kept for reference in rejected-patches/.

| Candidate | Verdict | Reason (checked against our trees) |
|---|---|---|
| 0.0.46 userptr page freed is wired again (6e3dec4/6cf9b861, i-121) | SKIP, already fixed | Upstream race: vm_page_unwire drops the wire count, vm_page_free removes the run later, a pin can wire a dying page. Ours (`gpu/xegfx/shim/src/fbsd/xg_vm.c`): `xg_vm_user_page_hold` (l.~520) pins under `xg_vm_mtx`; `xg_vm_user_unwire` (l.571) does the lookup, `vm_page_drop` and the trie REMOVE of the last wiring in the same `xg_vm_mtx` section, and `vm_page_unwire`/`_noq` (l.1235-1260) always route USER pages through it, so a USER run in the trie always has >=1 wiring and no dying-run window exists. A pin that loses an insert race re-looks up in its `for(;;)`. Taking upstream's `xg_vm_run_wire_user` would add a second lock-protected path to a design that has none of the race. |
| 0.0.47 null fmt in xg_vsnprintf (0bd841b / d4dec5e) | SKIP | Only fires on pre-Meteor-Lake (i915 ISA-bridge lookup names a kobject after a driverless device). Never reached on Arrow Lake (upstream says the same). A NULL-format guard is a symptom guard, not a fix of the lookup (root-cause-not-guards). |
| 0.0.47 iGPU class 0380 probe (d4dec5e) | SKIP | Only for a MUX in discrete mode; our iGPU is class 0300 and there is no dGPU. |
| 0.0.48 stage 4 moves boot fb out of GuC area (3df7fcb, dc12540, 6382162, 52d8def, b1d5cd9) | SKIP, not applicable | Our boot surface: ioreg XeGfxProbe plane-surf-1-a = 0xff600000, which is at/above GUC_GGTT_TOP 0xfee00000; upstream's own rule leaves such a surface alone ("starts at or above it"). We already reserve it (`xg_kext.cpp` l.1624-1630, `xg_i915_reserve_bootfb`, -ENOSPC above the top is expected, N-256). After K2 PLANE_SURF is 0x17cb000, owned by XeGfxDisplay, whose fastboot console copy (patch 47) reads the GOP console, not the GGTT entries. The move code (xg_fbreloc.h 225 lines, "not booted") would add an abort-before-i915 path (stage 4 returns <0), a new way to lose graphics at boot, for a case that does not occur here. |
| accel 0.2 bulk panel copy at vblank (9c27bbae) | SKIP, dead path | Lives in the head-4 CPU copy (`nvrm-accel.cpp` ~l.4635). Here gIopXeFlip/Defer = 1: 44121 flips, `debug.xegfxaccel_iop_copy_last_us/max_us/sum_us` = 0, i.e. the copy is never taken. Our X-series plane flip replaces it. |
| accel 0.3-0.9 i-119 debug windows (mmio, dpcd, crop, fb_pat) | SKIP | Diagnostics; add register/DPCD windows and sysctls to the accel. |
| IntelFB 0.6-0.10 (vram totalmb, EDID over AUX, gen name, hw cursor, ggtt cursor, guard clear) | SKIP, covered | XeGfxIntelFB 0.5 is loaded but not the framebuffer ("IntelFB not running" in debug.xegfx_timing); XeGfxDisplay 0.7.5 serves the panel: ioreg shows `VRAM,totalMB` = 0x4000, `model` = "Intel Arc 140T Graphics", timing from the embedded EDID DTD, hw cursor path (`hwCursorOn`). Nothing here would run. |
| 0.0.45 gtawake / irqoff_check switches (bc094e1, 3052b8ea) | SKIP | Off-by-default A/B for a Legion freeze (i-116); `xg_i915_gtawake` adds forcewake on all domains in xg_i915_exec.c. Not needed, no switch use. We already carry the irqoff checker. |
| xegfxagdc 0.1.1 fbcapex (732c6867) | SKIP | Off by default; our installed XeGfxAGDC is already 0.1.1 and works (fbmap n=3). |
| link.sh NO_LINKCHECK, kpi_split saved exports (b3eee07, 0c7019c) | SKIP | Build tooling; our fullbuild runs the link/kpi/shadow checks every time and we want them. |
| Metal plugin / translator (many i-119 fixes, 02ca4333, 2b9e3b22 barrier) | SKIP, not provable | XeMTLDriver is binary-patched (Honor bundle + byte patches, HP-NOTES); no proof the installed binary is built from this plugin source, so source changes cannot be ported. |
| NVIDIA/nullmoth 2.5.x, NVRM, NMHDA | n/a | Not used here. |

No candidate adds an all-CPU mp_rendezvous/mp_cpus_call (grep of the six rejected patches: none), so nothing was
rejected on that rule.

## Proven vs untested
Proven (offline): the gate above (three bit-exact rebuilds), link/kpi/shadow checks, no cross-CPU imports in the installed
binaries, and the code reading behind each verdict (file and line cited). Read-only runtime facts used: sysctl
debug.xegfxaccel_iop_*, ioreg XeGfxProbe/XeGfxPost/VRAM,totalMB.
Not done, because no code changed: core19/accel 0.1.27/display 0.7.6 builds, byte-search of new code, double builds of
new code. Untested: nothing was run on the GPU. The xg_vm race argument is a source argument, not a live reproduction.
A later reader who wants 0.0.46 anyway: rejected-patches/0.0.46-userptr-6e3dec4.patch.

## Install
None. There is nothing to install and nothing to roll back; core18b stays installed (rollback of core18b itself is
unchanged: usb/gpu-kernel-core18-20261219/install-core18.sh rollback). No install script was written, since one that
changes nothing would only add risk.
