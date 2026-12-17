# ac-unplug-20261217 / xegfx-core: SAGV / QGV / FIFO-underrun audit (suspect 5)

Bug: about 1 s after AC is unplugged, the internal panel shows distortion for 2-3 s, with a short GPU hiccup.
This directory checks one hypothesis only. The hypothesis is that a memory-frequency (SAGV/QGV point) change at
AC->DC starves the display FIFO. Nothing here is installed. No boot-arg or config.plist change is needed.

## Verdict

SAGV/QGV is **not supported by the evidence** as a cause. Our port runs the unmodified upstream i915 (Linux 6.14)
SAGV, QGV and pmdemand logic for display ver 14. No local stub disables any of it. No underrun was reported during
this boot, including the unplug window. The distortion timing matches the flip path instead (composites armed
before they finished; handled separately in XeGfxAccel).

Staged: only a read-only diagnostic, core-bwdiag. It lets the next unplug test prove or rule out a QGV/SAGV change
directly.

## Evidence

Unplug: `PMRD: ... ac 0` at 00:57:53.594 (evidence/kernel-005750-005802.txt).

- 00:57:54.551: `iop: surface 17: its composite finished 201692 us after the flip stopped waiting for it`. That is
  0.96 s after unplug, which matches "about 1 s". The same lines appear again at 54.591. This is the flip path.
- 00:57:54.376: `GT min frequency -> 1800 MHz`. This is the coremonitor helper's battery profile (gpu_min 2250 -> 1800).
  It is a GT clock change, not a memory-clock change.
- `log show --last 3h` with `underrun|pmdemand|sagv|qgv|pcode`: no kernel line from XeGfx/drm this boot (boot 00:31:45).
  The only hits were IOHID noise from the previous boot.
- The window 00:57:50-00:58:00 has no drm `*ERROR*` line. drm_err lines do reach the log: `*ERROR* GT1: GSC proxy`
  at boot proves it.

### Can an underrun be reported? Yes

- Running config (`debug.xegfx_env`): `i915_xegfx_kms=3`. The boot did a full i915 atomic modeset on pipe A:
  `kms: committed 1920x1200@60/8bpc ok: modeset ...` in `debug.xegfx_disp`.
- A full modeset arms underrun reporting in `intel_ddi_pre_enable()` (drm-kmod display/intel_ddi.c:3000). This
  unmasks `GEN8_PIPE_FIFO_UNDERRUN` via `bdw_set_fifo_underrun_reporting()` (intel_fifo_underrun.c:194).
- The K1/K3 branch of `intel_modeset_setup_hw_state()` skips `intel_sanitize_fifo_underrun_reporting()`
  (overlay xkpi/src/i915/intel_modeset_setup.c:976-997). The boot modeset re-arms it anyway.
- The DE pipe IRQ is serviced through `IOFilterInterruptEventSource` (shim xnu/xg_pci.cpp:223). The handler is
  upstream `gen8_de_pipe` -> `intel_cpu_fifo_underrun_irq_handler()` (intel_display_irq.c:1180,
  intel_fifo_underrun.c:382). That handler logs `CPU pipe A FIFO underrun` once, then disarms until the next modeset.
- Caveat (not proven live): nothing read the IMR bit at runtime. Patch 46 adds that readout.

### Does the port drop upstream SAGV/QGV protection? No

drm-kmod is `c16de0f9` ("Reduce diff with Linux 6.14"). `git status` is clean. bw/pmdemand/watermark/underrun
objects compile from it unmodified. The local overlays (`xkpi/src/i915/*.c`) do not touch them:

- `intel_bw_init_hw()` is called (overlay i915_driver.c:581). `intel_dram_detect()` is called (:579).
  For display ver 14 it runs `tgl_get_bw_info(mtl_sa_info)` (intel_bw.c:741-748). QGV points are read from
  `MTL_MEM_SS_INFO_QGV_POINT_*` (`mtl_read_qgv_point_info`, intel_bw.c:179).
- SAGV block time is `MTL_LATENCY_SAGV` (`intel_sagv_block_time`, skl_watermark.c:90-95).
- MTL has hardware SAGV watermarks (`HAS_HW_SAGV_WM`, intel_display_device.h:169). `use_sagv_wm` is therefore
  0 (skl_watermark.c:488). The hardware switches to the SAGV WM itself.
- A pipe whose SAGV wm0 is not enabled sets `pipe_sagv_reject` (`tgl_crtc_can_enable_sagv`, skl_watermark.c:407-424).
  On ver 14, `mtl_find_qgv_points()` (intel_bw.c:963) then sets `qgv_point_peakbw = U16_MAX`. That value goes to
  PCODE as pmdemand `qclk_gv_bw` (intel_pmdemand.c:363, program 572, pre/post 631/654). This is how MTL blocks
  SAGV. Upstream does the same.
- `icl_pcode_restrict_qgv_points()` returns 0 on ver >= 14 (intel_bw.c:156). This is upstream behaviour, not a
  stub: on MTL, pmdemand replaces the ICL QGV mask mailbox.
- XeGfx-local code: `xegfx_no_display` in the intel_display_device.c overlay is off (`i915_xegfx_no_display=0`).
  The K1/K3 hooks (intel_display_driver.c:500-507, intel_modeset_setup.c:976) skip sanitize and the initial commit
  only. The K3 commit path is a real `drm_atomic_commit`, so bw/pmdemand/WM run.
- The accel flips write only `PLANE_SURF` (xg_display_hook.c `XG_PLANE_SURF_1`). Tiling/CCS changes go through
  i915 plane commits (xg_display_hook.c:2310 ff.), so watermarks and DDB match what is scanned.
- The cursor is enabled once by an i915 commit, so i915 allocates DDB and WM for it (xg_display_hook.c:2431-2440).
  After that it is moved through raw CUR_* writes.

### Why it does not fit the symptom (speculative, reasoned)

- An SAGV switch with inadequate watermarks gives a one-shot underrun: a flash, or a few bad lines, per switch.
  It does not give 2-3 s of distortion. It would also show on load-driven SAGV switches on AC, not only at unplug.
- Display bandwidth is about 0.55 GB/s (1920x1200x60x4 B). Any QGV point covers it.

## What could still be wrong (unproven, the diagnostic checks it)

- PCODE/BIOS might change the enabled QGV set on DC. Then `MTL_MEM_SS_INFO_GLOBAL` "enabled qgv" differs on AC
  and on battery.
- Underrun reporting might not actually be armed. Then `underrun reporting off` appears, or `DE_PIPE_IMR_A` shows
  `masked` with pipe A active.

## Staged: core-bwdiag (patch 46): read-only diagnostic

| file | sha256 |
|---|---|
| core-bwdiag/XeGfx.kext/Contents/MacOS/XeGfx | e0b97d09fb7508bfb38483c9557e1ceb207605b7c054588560eddde6279e8d38 |

- Base: the installed core-s0ix45 `e5148648`. `build-core-bwdiag.sh` copies core-x6b fresh (`cp -Rc`) and checks
  gate 1 (`b46429e3`). It then applies kit patches 44+45 and checks gate 2 (`e5148648`, the installed binary).
  Then it applies patch 46 and builds twice. Both builds gave `e0b97d09`. `nm -u` is identical to e5148648
  (`undef-core-bwdiag.txt`).
- Patch 46 changes:
  - xg_display_hook.c: `xg_display_dump_text()` appends `bw:` lines built at read time.
  - xg_kext.cpp: the `debug.xegfx_disp` buffer grows from 16 KB to 20 KB. The boot dump already fills 16 KB.
- The patch makes no register writes. MMIO reads happen only while pipe A's power domain is already on
  (`intel_display_power_get_if_enabled`). It never powers anything up. It runs in thread context only.
- Kill switch: none is needed. The code runs only when someone reads `debug.xegfx_disp`, and behaviour is
  unchanged. Rollback: `core-back`.

Output (`sysctl -n debug.xegfx_disp | grep '^bw:'`):
```
bw: sagv status S (1 disabled 2 enabled 3 not controlled) block_time T us enable_sagv 1 dram type D channels C qgv_points N
bw: qgv i deratedbw .. peakbw .. MB/s                 (i915's table from init)
bw: pipe A underrun reporting armed|off               (off with pipe A active = an underrun happened, or never armed)
bw: hw MEM_SS_INFO_GLOBAL 0x.. (ddr . ch . enabled qgv N) PMDEMAND_REQ 0x.. 0x.. (qclk_gv_bw B x100MB/s, ...)
    LATENCY_SAGV 0x.. DE_PIPE_IMR_A 0x.. (underrun masked|unmasked)
bw: hw qgv i dclk M MHz                               (live point table)
```
`qclk_gv_bw 65535` means i915 asked PCODE to block SAGV (watermarks cannot tolerate the block time).

## Install, test, rollback (the user runs these; one change per boot)

```
bash ~/hackintosh/usb/ac-unplug-20261217/xegfx-core/install-xegfx-bwdiag.sh status
sudo bash ~/hackintosh/usb/ac-unplug-20261217/xegfx-core/install-xegfx-bwdiag.sh core      # only over e5148648
# reboot, then: on AC
bash ~/hackintosh/usb/ac-unplug-20261217/xegfx-core/install-xegfx-bwdiag.sh snap ac
# unplug, wait about 5 s
bash ~/hackintosh/usb/ac-unplug-20261217/xegfx-core/install-xegfx-bwdiag.sh snap dc
/usr/bin/log show --last 5m --predicate 'process == "kernel" AND eventMessage CONTAINS[c] "underrun"'
```
How to read the results:
- `enabled qgv`, the hw dclk list or `qclk_gv_bw` differ between snap-ac and snap-dc: firmware changes QGV on DC.
  Look again at suspect 5.
- They are identical, reporting stays `armed`/`unmasked`, and no underrun is logged: SAGV/QGV is ruled out.

Rollback: `sudo bash .../install-xegfx-bwdiag.sh core-back`. This restores e5148648 from /var/db/hp-xegfx-bwdiag or
from usb/xegfx-s0ix-20261216/core-s0ix45. Reboot after it.

The installer refuses to run if the installed core is not e5148648 or e0b97d09. Another fix (for example a new
XeGfxAccel-related core) may be installed first. In that case, rebase patch 46 onto that core. It only touches
xg_display_hook.c (end of file + `xg_display_dump_text`) and one constant in xg_kext.cpp.

## Files

- `patches/46-xegfx-core-bwdiag.patch`: the patch, against core-s0ix45 sources.
- `build-core-bwdiag.sh`: gates + build. The tree is `~/hackintosh/src/ac-unplug-20261217/xegfx-core/tree`.
  Pre-edit copies are in `.../xegfx-core/pre/`.
- `install-xegfx-bwdiag.sh`: status / core / core-back / snap.
- `core-bwdiag/XeGfx.kext`, `undef-core-bwdiag.txt`, `SHA256SUMS`.
