# gpu-4k-20261217: GPU framebuffer and performance on 4K heads (internal HiDPI, DELL, LG 4K)

Status: measured, nothing installed, **no kext built**. This kit contains:
- a fresh-process 4K composite benchmark;
- a per-head status readout and capture script (no sudo);
- one zero-build opt-in (compressed scan-out on the internal panel);
- the design for the top lever (external Tile4/CCS scan-out), which can't be built safely without the externals attached for testing.

Machine state at measurement (12-17 01:3x, AC, internal panel only, HiDPI 3840x2400; DELL and LG not connected):
- core e5148648, XeGfxDisplay 0.7.2 (148625e7), XeGfxAccel 0.1.24 (57d9411e, `xegfxx11=1`), XeMTLDriver 601ea68b, `XEMTL_ASYNC_SURFACE_UPLOAD=1`.

## Ranked levers (measured gain first)

| # | Lever | Measured | Status |
|---|---|---|---|
| 1 | **LG 4K (and DELL): Tile4 scan-out for external heads** (private Tile4/CCS image per scan-out surface, flipped zero-copy) | 3840x2160 WindowServer-like composite: **linear 6.3-7.7 ms vs Tile4 2.6-3.7 ms (2.1-2.4x)**. Sustained 4K: 131 vs 333 frames/s. DELL-size 1920x1080/1200: 2.4-2.9 vs 1.6-2.0 ms. | **Design only** (below). Needs plugin + accel + core; can't be tested without the displays attached. |
| 2 | Internal 1920x1200 (non-HiDPI): compressed scan-out (existing XeMTL path, never enabled here) | Composite 2.5-2.9 ms linear vs 1.6-2.0 ms tiled. But it replaces X11's early completion (X11 falls back on Tile4/CCS frames). | **Opt-in staged:** `ccs-on` (flag file, reboot). Net effect unproven: A/B on hardware. |
| 3 | Page-off style "draw Tile4, de-tile into the linear pages" for externals | 4K: tile4+de-tile 4.9-5.8 ms vs linear 6.3-7.7 ms. The de-tile blit alone costs 2.3-3.5 ms of GPU time (a linear-to-linear copy costs 1.2-1.3 ms). | Not worth it: about 20 % gain, plus a synchronous page-off per scan. Item 1 is the real fix. |
| 4 | X11/X12-style early completion for external heads | External heads already complete at the arming write (X7) with a pipelined latch (X9). A 4K shadow copy costs 1.85-2.2 ms CPU (movnti, 31.6 MB) or 1.2-1.3 ms GPU per frame. hidpi-perf: the vblank-miss class it removes is 1-2 % of lost time. | Not built: cost greater than gain. |
| 5 | GT floor | Bench at floor 2250: act avg 1.92-2.07 GHz, min 1.35-1.6, `X7 GT limit ... logged: PL4`. Package 68-79 °C. A floor cannot lift a PL4 cap. | No change. If wanted, A/B with `gpu-perf-20261216/tools/gt-floor-ab.sh` (sudo). Provisional advice there: AC 1800 / DC 1200. |
| 6 | Memory bandwidth / QGV | Scan-out reads for all three heads at 60 Hz are about 4.8 GB/s (HiDPI plane 2.2, LG 2.0, DELL 0.55). Measured GPU copy bandwidth: 60-65 GB/s. | Not a limiter. A QGV readout exists in `ac-unplug-20261217/xegfx-core` (core-bwdiag, diagnostic). |
| 7 | PSR/FBC on the internal panel | `psr 0`, `enable_psr 0`. The eDP link is 2 x HBR (2.7 Gbit/s), 86 % used. | A power lever, not a performance lever. Not touched. |

## Why the external heads never get Tile4 (question 2)

There are two independent reasons. Both are proven from the source and the numbers; the second also explains the internal panel.

1. **The accel never names external surfaces as scan-out surfaces.**
   - `nvXeScanoutNote()` is called only in the head-4 flip (nvrm-accel.cpp, 0.1.25 tree, l.3260).
   - The plugin draws a surface Tile4 only when selector 2/13 answers bit 0 for it (`nvXeTile4Reply`).
   - So frames for heads 5 and 6 are always linear. `nvX3Flip` also requires a linear plane (`PLANE_CTL & 7<<10 == 0`, stride in 64-byte units) and refuses tiled frames (`"tiled frame"`).
   - The core can change the layout only on pipe A (`xg_display_kms_plane_layout2` re-commits `gXgKmsFb`). There is no per-pipe variant for the X3 instances (`gXgX3Inst[].fb`).

2. **In-place Tile4 needs whole 32-row tiles inside the IOSurface, and WindowServer's surfaces are sized exactly.**
   - XeMTL `nvmtl_vk_image_create_buffer_alias_lifetime_body` refuses with `"whole tiles overrun the buffer"` when `pitch x align32(h) > buffer size`. The string is present in the installed 601ea68b.
   - The X8 log shows 8100 pages for a 3840x2160 surface, so there is no slack. Results by size:

     | size | IOSurface bytes | Tile4 needs | result |
     |---|---|---|---|
     | 3840x2400 (HiDPI panel) | 36,864,000 | 36,864,000 | **OK**: this is why only HiDPI gets `tile4_frames` |
     | 3840x2160 (LG) | 33,177,600 | 33,423,360 | refused |
     | 1920x1200 (panel non-HiDPI, DELL U2419HC) | 9,216,000 | 9,338,880 | refused |
     | 1920x1080 | 8,294,400 | 8,355,840 | refused |
     | 2560x1440 | 14,745,600 | 14,745,600 | OK |

   - The plugin counts failures in one global counter (`t4fail >= 3` freezes every re-layout). **Speculative:** booting in non-HiDPI and then switching to HiDPI may leave HiDPI linear until the next reboot. Check with `status` (Tile4 frames vs flips) after such a switch.
   - Consequence: "make WindowServer's external framebuffers Tile4 in place" is **impossible for 2160/1200/1080 heights**. The surface has to be drawn into a *private* tiled image with room for whole tiles. That is exactly what the existing compressed-scan-out path (§37.14: plugin selector 9 registers a private MTL_RC_CCS GEM image, the accel maps its pages, plane layout 2) does for head 4.

## Design for lever 1 (not built): external private Tile4/CCS scan-out ("4K-E1")

Components, stacked on the current bases: XeGfxAccel 0.1.25 (ac-unplug kit), and for the core change core efc001e2 (boot-logo kit; boot-logo's core patch "46" and Display patch "47" are a different series from ac-unplug's accel "47"). Use distinct names: `gpu4k-core-E1`, `gpu4k-accel-E1`.

1. **gpu4k-core-E1:** `xgExtPlaneLayout2(pipe, want, cur, ccsOff, ccsPitch)`. This re-commits `gXgX3Inst[i].fb` with `I915_FORMAT_MOD_4_TILED[_MTL_RC_CCS]`, plane-only, as `xg_display_kms_plane_layout2` does for pipe A, with a placeholder object grown for whole tiles plus CCS. i915 then recomputes the watermarks and DDB for the tiled plane. Any ext mode commit returns the plane to linear, and the accel re-reads PLANE_CTL every frame anyway.
2. **gpu4k-accel-E1:**
   - Per-head scan-out ID notes for heads 5/6, answered in `nvXeTile4Reply` only while gate `xegfxextccs=1`.
   - `nvX3Flip` accepts a frame whose surface has a registered CCS image (`nvXeCcsTake`). It maps the image's pages (pixels + CCS) into the head's slot and asks the core for layout 2 with that CCS offset/pitch. The stride check uses 128-byte tile units. Linear frames switch the plane back to linear first.
   - It reuses the panel's 20-switches/10 s guard per head.
   - The copy fallback never copies a tiled frame: for that frame it drops back to linear and keeps the old image.
   - Kill switch: `sysctl debug.xegfxaccel_extccs=0`.
3. **XeMTL:** no change if the plugin keys compressed images on "is scan-out" plus `.xemtl-ccs` (the installed binary has the strings; to verify on hardware). Plugin tables hold 8 scan-out IDs. With 3 heads x 2-3 surfaces that is borderline, so watch for re-registrations.
4. **Test gate:** LG + DELL attached. Use `capture` (timeline, X3 per-head fps) before and after. Expect LG composite -50 %. Whether the LG's fps rises from about 40 to 60 depends on the composite being the limit: **speculative** until a capture with the LG shows `ws-late` vs `composite`.

Estimated at 2-4 days plus hardware iterations. Risk is medium-high: the flip worker and the CCS bookkeeping are the most delicate code in the accel.

## Lever 2: compressed scan-out on the internal panel (opt-in, no build)

What it is:
- An existing path (upstream §37.14/§37.17) that the accel already supports (`debug.xegfxaccel_iop_xe_ccs = 1`, `ccs_frames 0`).
- The installed XeMTL enables it only when WindowServer starts with `/Library/GPUBundles/.xemtl-ccs`.
- Scan-out surfaces are then drawn into private Tile4 + CCS images: any height, compressed, zero-copy.

Expected effects:
- **Non-HiDPI 1920x1200:** composite about 1 ms cheaper per frame. X11 shadow copies stop (`tiled/ccs` fallbacks), so frames complete at latch again.
- **HiDPI:** already Tile4. CCS adds compression (bandwidth), gain unmeasured.

Known risks:
- Upstream history of Chromium Tile4/CCS corruption (Fromnowon 0036).
- The plugin turns fast clears off when it is enabled. The bench showed no difference with this workload.

## Measurements

- `measurements/gpu4kbench-installed-601ea68b-run{1,2}.txt`: two runs, 4 s sustained.
- `gpu4kbench-ccsflag-A.txt` / `-noflag-B.txt`: the flag file present for about 40 s in /private/tmp during a bench process only, then removed. No difference, as expected outside WindowServer.
- `evidence/capture-idle-hidpi-selftest/`: capture self-test on the idle HiDPI desktop (WindowServer-late gaps, as hidpi-perf found).
- Link check, internal: eDP 1920x1200@60 needs 3.70 Gbit/s on 2 x 2.7 Gbit/s (86 %).
- LG arithmetic: 3840x2160@60 at about 533 MHz is 12.8 Gbit/s.
  - 4 x HBR2 (17.28): 74 %.
  - 2 x HBR3 (12.96): 99 %.
  - 2 x HBR2: impossible without DSC.
  - `status` prints the real lanes/rate/DSC per pipe once the LG is attached. A USB-C hub that also carries USB 3 data gives only 2 lanes.

## User steps

```
K=~/hackintosh/usb/gpu-4k-20261217/install-gpu-4k.sh
bash $K status                       # per head, no sudo
# 1) Evidence first (no change): connect LG (USB-C) + DELL (HDMI), extended desktop.
bash $K capture 15 lg-video          # play a 4K60 video on the LG during the 15 s
bash $K capture 15 lg-mc             # Mission Control x3 with the pointer on the LG
bash $K capture 15 dell              # drag a window on the DELL
sudo bash $K capture 8 ws-sample     # optional: adds a 5 s `sample WindowServer`
bash $K bench                        # fresh-process 4K bench, any time
# 2) Optional A/B, one change per boot: internal compressed scan-out
sudo bash $K ccs-on    -> reboot -> bash $K status (CCS frames rising, X11 'tiled/ccs' fallbacks) -> same captures
```

Send the capture folders back. They decide whether lever 1 should be built: the LG `composite` vs `ws-late` share, X3 head-6 fps, page-off rows for head-6 surfaces, and the pipe C link line.

## Test plan (after ccs-on, and later for lever 1)

- **LG 4K:**
  - 4K60 video for 60 s. Check X3 head-6 fps, flips rising, latch miss 0.
  - Mission Control x3 on the LG.
  - Chrome scroll on the LG (watch for tile corruption).
- **DELL:** window drag and scroll. No black or stale frames. Head-5 fps.
- **Internal HiDPI:** Mission Control. `status` must still show Tile4 frames close to flips. With ccs-on, CCS frames rise.
- **Internal non-HiDPI:** the same, plus text rendering (garbled-text history).
- Hot-unplug and replug the LG. The panel stays live.

## Rollback

- `sudo bash $K ccs-off`, then reboot.
- Immediate, no reboot (try in this order):
  - `sudo touch /private/tmp/xemtl-no-ccs`: the plugin's periodic switch.
  - `sudo sysctl debug.xegfxaccel_iop_xe_ccs=0`: the accel stops using CCS images. **Unverified:** whether the surfaces' own pages are then current; they may show stale frames until the reboot.
  - Then run `ccs-off` and reboot.
- If WindowServer won't come up: boot the OC profile (XeMTL not loaded), run `sudo rm /Library/GPUBundles/.xemtl-ccs`, then reboot.

## Proven vs speculative

**Proven:**
- The bench numbers (2 runs, de-tile pixel check ok).
- Tile4 refusal by height (source rule + installed binary string + X8 page count).
- External surfaces never noted (source).
- PL4 limit logged during load.
- Internal link use.

**Speculative:**
- How far lever 1 lifts the LG's fps (needs a capture).
- The net effect of ccs-on with X11.
- That the installed XeMTL makes CCS images for scan-out surfaces exactly as the archived source describes.
- That the `t4fail` freeze survives a HiDPI switch.

## Files

- `install-gpu-4k.sh`: status / capture / bench / ccs-on / ccs-off.
- `tools/gpu4kbench.m` (+ `xemtl_load.h`, `GB_DRIVER=` works) and the binary `tools/gpu4kbench`.
  - Build: `clang -fobjc-arc -O2 -o gpu4kbench gpu4kbench.m -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo -framework IOKit`.
- `measurements/`, `evidence/`.
- `SHA256SUMS`.
