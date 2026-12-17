# extdisp-fix-20261215: keep the internal eDP alive when the X1 HDMI / Type-C mirror turns on

**Status: built and staged, nothing installed.** You install it yourself with `sudo` and change one thing per boot (see Install).

| file | sha256 | what |
|---|---|---|
| `core/XeGfx.kext` | `5b1869b38346293e213450cc451637faa78e41c41a6f6f97dfa150225680b85c` (LC_UUID `B3E719CD-83A9-3EF6-85A1-A70BCBC617A5`) | core 216c87ee + `patches/06-xegfx-core-x2-extdisp-dsb-off.patch` ("X2") |
| `patches/06-…patch` | see SHA256SUMS | the only source change: `gpu/xkpi/src/i915/xg_display_hook.c` |
| `build-core.sh` | | copies core-idrfix, applies 03 + 05, checks that it rebuilds **216c87ee**, applies 06, builds twice, runs the marker checks, stages the kext |
| `install-extdisp-fix.sh` | | `status` / `core` / `ext 1\|2\|off` / `core-restore` |
| `evidence/` | | the 16:40 boot: XeGfx log, display kernel excerpt, ioreg of the KMS framebuffer (panel serial redacted), System Information, WindowServer crash summary, 2-day history of commit timings |

## Reproducibility

- **Gate:** the unmodified tree (core-idrfix copy + patches 03 + 05) rebuilds `216c87ee074ca4bb…`, UUID 47C81B70. That is the running core.
- **With patch 06:** two builds both gave `5b1869b3…`. A third, from-scratch run of `build-core.sh` gave the same hash.
- **What stayed the same:** Info.plist (still 0.0.44, like the earlier core bundles), undefined symbols (`nm -u`), exported symbols, and the warning count. The link, kpi and shadow checks pass.
- **What is new in the binary:** 3 log strings (`kms: X2 prepare…`, `kms: X2 health…`, `kms: X2 pipe %c off…`).

## Root cause

### Proven (from the 16:40 boot log and the drm-kmod c16de0f source the core is built from)

1. **The X1 commit included pipe A without a modeset.**
   - At the K2 boot commit, pipe A owned the whole DBUF ("plane visible ddb 0..4054").
   - Enabling pipe B makes i915 split the DDB (`skl_compute_ddb` → `skl_ddb_add_affected_planes`). That puts pipe A's primary plane into the same atomic state as a plane update (`update_planes`).
   - It is not a modeset: cdclk stayed 172800, and this drm-kmod changes MBUS joining in sync with vblank, without forcing a modeset.
   - Pipe A's plane is unscaled (1920x1200 on 1920x1200), and pipe A has no PSR and no VRR.
2. **For such a crtc, `intel_atomic_dsb_prepare()` sets `use_dsb = true`** (`intel_display.c:7659`).
   - The plane and DDB writes then go into a DSB buffer. `intel_update_crtc()` arms pipe A's flip_done on `crtc->dsb_event`.
   - Only the **DSB interrupt** completes that flip_done (`intel_dsb_irq_handler`), not the vblank interrupt.
3. **Pipe A's X1 flip_done never completed, while pipe A's vblank interrupts worked.**
   - 16:40:47.051 `[CRTC:82:pipe A] flip_done timed out` (after the 10 s helper timeout).
   - The next commit on pipe A (colour, 16:41:07.9) waited on that same commit: `flip_done timed out` + `[CRTC:82:pipe A] commit wait timed out` at 16:41:17.879, 30 s later.
   - Meanwhile pipe A's vblank counter kept running: `vbl … count=1540` from the E3 vblank wait.
   - The commit after that took **13.8 ms**.
4. **The DSB had never been used before on this machine, and nothing had turned it off before X1 ran.**
   - `display.params.enable_dsb` defaults to true.
   - The only thing that clears it is `xg_display_kms_colour()` ("LUT loads go through MMIO, not the DSB, which nothing else here uses yet"). Its first run is when WindowServer starts.
   - On every earlier boot, the pipe A plane commits were scaled A1 desktops (1600x1200 → 1920x1200, `scaler_users` ≠ 0 → no DSB), modesets, or colour-only.
   - So X1 at boot is the first commit to go through the DSB. Every commit after the first colour commit works (DSB off).
5. **The vblank WARNs on pipe B have a separate, harmless cause.**
   - K1 skips `intel_modeset_setup_hw_state`'s `drm_crtc_vblank_reset()` for the idle pipes (`intel_modeset_setup.c`, K1 branch).
   - So pipe B's vblank was never in "modeset" state, and enabling it hit `assert_vblank_disabled` ("vblank assertion failure (expected off, current on)"), the `drm_crtc_vblank_restore` WARN (`!config.disable_immediate`) and the `set_max_vblank_count` WARN (`!inmodeset`).
   - These are warnings only. Pipe B worked: the HDMI showed the desktop.
6. **The WindowServer SIGABRT is not caused by X1.**
   - The same `CA::OGL::Context::push_surface` assert (via `FlattenNode::retain_surface`) is in `WindowServer-2026-12-14-224454.ips` and `WindowServer-2026-12-15-001303.ips`, from boots without the mirror. See `evidence/windowserver-crash-summary.txt`.
   - It is a separate, pre-existing compositor problem.
7. **NMXAccel "J1: joiner ON, pipe B PLANE_SURF delta 0x0" is the X1 design working as intended, not a bug.**
   - `xg_display_kms_joiner_info()` reports the mirror as "active, delta 0", so the accel writes the frame to both PLANE_SURF_A and PLANE_SURF_B.
   - Later J1 lines show both registers following the frames: `PLANE_SURF A 0x84a50000 B 0x84a50000`.
   - So the accel already presents to both pipes, and the internal panel going dark is not a presentation problem.

### Inferred / speculative

- **Why the eDP went dark.**
  - Most likely, the DSB program never ran (properly). Then pipe A's new, smaller DDB and watermarks never reached PLANE_BUF_CFG/WM, while pipe B was given the upper half. The two pipes' DDBs overlapped, giving `CPU pipe A FIFO underrun` and a black eDP.
  - Later commits never rewrote A's DDB registers, because i915 believed they were already correct. So the panel stayed dark.
  - I could not read PLANE_BUF_CFG_1_A on the live system without root. X2 now logs it (see below), so the next boot proves or disproves this.
- **Why the DSB does not work here** (not proven): the DSB buffer is an `I915_CACHE_NONE` internal object mapped `I915_MAP_WC` through XeGfx's vmap.
  - If that mapping ends up cacheable on XNU, the DSB engine reads stale memory and never reaches the interrupt instruction.
  - The other possibility is that the DSB ran but its interrupt is lost. Then the panel would not have underrun, so that is less consistent with the evidence.
  - Either way, the fix does not depend on which one it is.
- **What I ruled out** (from the request's list):
  - **CDCLK:** unchanged at 172800 kHz, enough for 154 + 148.5 MHz at 2 pixels/clock.
  - **DBUF slices / MBUS:** upstream already computes and commits both pipes in one atomic state, ordered by `skl_commit_modeset_enables`.
  - **Shared plane surface:** both planes scanning one GGTT vma is fine. Pipe B's plane has its own state and its own scaler.
  - None of these needs X1-specific code, once pipe A's update goes through MMIO with vblank evasion.

## The fix (patch 06, "X2")

Everything is inside `xg_kms_ext_setup()`, after its `level < 1` return. With NVRAM `xegfx-disp-ext` unset, none of it runs, and the core behaves exactly like 216c87ee.

1. **`xg_kms_ext_prepare()`:**
   - Sets `display->params.enable_dsb = false`, which the colour path already does. Pipe A's DDB/plane update then goes through MMIO under vblank evasion, and its flip_done comes from the vblank interrupt.
   - Calls `drm_crtc_vblank_reset()` on pipe B, as upstream's sanitize does.
   - Logs `kms: X2 prepare: DSB 1 -> 0 …`.
2. **`xg_kms_ext_health()`**, right after the X1 commit:
   - It is BAD if the commit took over 1 s (a flip_done timeout), or if pipe A underruns, is re-armed once, and underruns again within 100 ms.
   - It logs each pipe's committed DDB next to the raw `PLANE_BUF_CFG` register.
3. **Rollback if BAD:** `xg_kms_ext_off()` commits pipe B off (connector unbound, plane off). i915 gives pipe A its whole DDB back and pipe A's underrun reporting is re-armed. Then `X1 no external display mirrored` is logged and the internal panel stays. X1 is tried once per boot.

No change to NMXAccel/XeGfxAccel or XeGfxDisplay. macOS still sees one display: this is a hardware mirror. An extended desktop needs a second IOFramebuffer and scanout in XeGfxDisplay. That is future work, not in this patch.

## Install (you, with sudo): one change per boot, external monitor connected before power-on

0. Now, before anything else: `sudo nvram -d xegfx-disp-ext` and reboot. That is the known-good state.
1. `sudo bash ~/hackintosh/usb/extdisp-fix-20261215/install-extdisp-fix.sh core`
   - This puts the core into `arc-xegfx/video-system/core` and runs the existing `install-video-system.sh core` path (Aux KC rebuild, saves the previous core).
   - Reboot with no gate set. The result should be identical to today. Check `bash install-extdisp-fix.sh status`: running core `B3E719CD`.
2. `sudo bash install-extdisp-fix.sh ext 1` (HDMI only), connect HDMI, reboot.
3. Only after a good step 2: `ext 2` (HDMI + Type-C DP).

## Verify (no root)

`bash install-extdisp-fix.sh status` shows the X1/X2 lines from the current boot. What to look for:

- `kms: X2 prepare: DSB 1 -> 0 …, pipe B vblank reset, pipe A underrun reporting on`.
- No `vblank assertion failure` and no `flip_done timed out`.
- `kms: X1 commit HDMI-A-1 pipe B … -> 0 in <~300000 us`. Before the fix it was 10026722 us.
- `kms: X2 health pipe A: commit … us, underrun none; ddb A s..e hw 0x…, B s..e hw 0x… -> ok`.
  - The hw words decode as start = bits 11:0 and end = bits 27:16 (inclusive), so the register end is the state end − 1.
  - If the hw value does not match the state DDB, the DDB never reached the registers.
- On screen: both the internal panel and the HDMI show the desktop (HDMI letterboxed). System Information still lists one display.
- If you see `-> BAD, rolling back` followed by `kms: X2 pipe B off …: 0`: the internal panel must be back (HDMI dark). Send me that boot's log.

## Rollback

- **Mirror off:** `sudo bash install-extdisp-fix.sh ext off` (= `sudo nvram -d xegfx-disp-ext`), then reboot. With the gate off, the X2 core behaves like 216c87ee.
- **Previous core:** `sudo bash install-extdisp-fix.sh core-restore` puts 216c87ee back from `video-prores-mp4v-20261215/core` via the same installer path, deletes `xegfx-disp-ext`, and you reboot.
- **If the system will not boot to a desktop:** boot with the gate cleared. Use the OpenCore NVRAM reset, or Recovery Terminal `nvram -d xegfx-disp-ext`. The internal panel comes up on X2 or 216c87ee as before.

## Build

`bash ~/hackintosh/usb/extdisp-fix-20261215/build-core.sh`. It needs no sudo and works in `~/hackintosh/src/extdisp-fix/build`. The SDK is MacOSX15.4 (via `arc-xegfx/video/core-idrfix/build-idrfix.sh`), with `-ffile-prefix-map` as in idrfix.
