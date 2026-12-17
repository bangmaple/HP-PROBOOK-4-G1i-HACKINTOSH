# hidpi-perf-20261216: HiDPI ("looks like 1920x1200") animation stutter

Status: investigation only. **No kext is staged and nothing is installed.** The fix that was proposed ("X11/X12 must handle Tile4/CCS frames") was tested first, and the measurements show it would not remove the stutter. This kit gives the evidence, one capture script that needs sudo for the missing evidence, and the analysis tool.

Stack measured (12-16 21:5x, HiDPI 3840x2400 on the 1920x1200@60 panel, AC):
- core-x6b
- XeGfxDisplay 0.7.2
- XeGfxAccel 0.1.24 57d9411e with `xegfxx11=1`
- XeMTLDriver 601ea68b
- `XEMTL_ASYNC_SURFACE_UPLOAD=1`

Test load: Mission Control, opened and closed 3 times with `open -a "Mission Control"`, about 7 s per run.

## Answers to the four questions

### 1. Who does the 3840x2400 to 1920x1200 downscale

**Answer:** the display plane scaler, not WindowServer. Proven.
- `sysctl debug.xegfx_disp` shows:
  - `A1 setPlane 3840x2400 pitch 15360 -> raster 1920x1200`
  - `layout Tile4 3840x2400 pitch 15360`
- The pipe runs the 1920x1200@60 fixed mode.
- The accel flips WindowServer's 3840x2400 surfaces directly through GGTT slots (`iop_xe_flips` 11139, `flip_fail` 0, `flip_stride` 0).
- WindowServer composites at 3840x2400 and never runs a downscale pass of its own.
- There are no underruns or flip faults.

### 2. Why frames are tiled only in HiDPI, and how X11/X12 behave with them

**Frames are Tile4, not CCS.** Proven.
- Counters: `iop_xe_tile4_frames` 11022 of 11139 flips, `iop_xe_ccs_frames` 0, plane layout 1 (Tile4).
- So X11's "tiled/ccs" fallback, which counted 4431 and then 5851 frames, means Tile4.

**Tile4 here is already zero-copy.** Proven.
- The plane scans WindowServer's Tile4 surface directly through the existing §32.16 path.
- Only X11's early completion is missing.
- WindowServer alternates 2 surfaces (14/16, with 17 rarely). Ring-safe frames: 49 of 198. So E2/X10's zero-copy early signal is unsafe, as measured on 12-16.

**Why only HiDPI:** not proven.
- The plugin draws a surface Tile4 once the accel reports it "flipped lately" (selector 2/13, `nvXeScanoutNote`).
- The installed XeMTLDriver is a binary, and its re-layout rules differ from the archived source.
- The 1920x1200 case (`tile4_frames=0`, gpu-perf README) is therefore not explained here.

**Linear A/B (`/private/tmp/xemtl-no-tile4`, about 15 s, then removed; the plane went back to Tile4):**
- WindowServer drew linear, and X11/X12 engaged at 3840x2400 (109 early signals).
- Composite (pop->mark): median **8.5 ms** linear vs **2.8 ms** Tile4 (3x slower).
- X11 copy of 36.9 MB: average **2.9 ms**, maximum 15 ms.
- Slow gaps: **53 of 160 linear+X11** vs **51 of 187 Tile4 without X11**. Two frames in flight did not help.
- Do not use this flag.

**Copy cost offline (`tools/copybench.c`, user space, cold source):**
- movnti 36.9 MB: 1.9-3.3 ms, about 16 GB/s.
- A kernel X11 copy of Tile4 bytes would therefore cost about 2.3-3 ms of CPU and about 4.4 GB/s of memory traffic at 60 fps.

### 3. Composite cost at 4x pixels

Tile4 composite (pop->mark), median / p90:
- HiDPI: 2.8 / 10.8 ms.
- Non-HiDPI with X11: 1.0-1.8 / 1.9-7.7 ms (12-16 20:0x captures).

Linear at 4x pixels: 8.5 / 15.8 ms. Tile4 is the right layout for HiDPI and should stay on.

### 4. GT clock under HiDPI load

- SLPC min = req = 2250 MHz.
- Actual clock during Mission Control: 1400-1850 MHz.
- Limit reason `PL4`, now and logged (`X7 GT limit 0x01000100`).
- Package temperature 76-101 °C.
- GT utilisation samples were 4-29 %, so the GPU is not saturated on average.
- Raising the clock floor further is impossible (it is already at maximum).

## Where the lost time goes (the evidence that decides the fix)

`tools/tlclass.py` assigns each 20-100 ms gap to the stage that made it late:
- **ws-late:** WindowServer submitted the next frame more than 8 ms after our completion.
- **composite:** the GPU composite took more than 8 ms.
- **vblank:** the frame missed a vblank. This is the only class that early completion (X11/X12-on-Tile4) can remove.

| run | slow gaps | ws-late | composite | vblank |
|---|---|---|---|---|
| Tile4, no X11 (run 1) | 46 / 186 | 30 (1172 ms) | 14 (267 ms) | 2 (8 ms) |
| Tile4, no X11 (run 2) | 51 / 187 | 30 (951 ms) | 15 (347 ms) | 6 (26 ms) |
| linear + X11/X12 | 53 / 160 | 24 (926 ms) | 26 (293 ms) | 3 (15 ms) |

**Proven:**
- About **70-80 % of the lost time is WindowServer not having a frame ready**: sig->next from 26 ms up to 460 ms.
- About **20-25 % is late composites**: pop->mark up to 84-123 ms, and `mark_max_us` 201130, which hits the 200 ms mark timeout.
- **Vblank misses are 1-2 %.** The proposed XeGfxAccel 0.1.25 (raw Tile4 copy into the X11 shadows, plane kept Tile4) would only address this 1-2 %, while costing about 3 ms of CPU and 4.4 GB/s per frame on a package already at its PL4 limit. Not built.

**Also measured:**
- WindowServer used only **0.68 s of CPU over 7.2 s** of Mission Control (`ps -M`, all threads). Its main thread was not the busiest.
- So WindowServer is not CPU-bound and the GPU is mostly idle. **It is waiting on something.**

Candidates, none proven:
- A synchronous GPU round trip inside XeMTL (RC6 exit plus PL4-capped clock per wait).
- An implicit fence on an app or Dock surface (Fromnowon 0021).
- The Dock's CA transactions.

Only a WindowServer/Dock stack sample during the stutter can separate these, and that needs root.

## Next step for the user (one command, read-only, about 10 s)

```
sudo bash ~/hackintosh/usb/hidpi-perf-20261216/capture-hidpi.sh
```

- It opens and closes Mission Control 3 times by itself. Do not touch the trackpad while it runs.
- It saves `capture-<time>/` with:
  - `windowserver.sample.txt` and `dock.sample.txt`
  - `spindump.txt`: who is blocked, and on what
  - the timeline and its per-cause summary
  - GT samples, top, and WindowServer per-thread CPU before and after
- It changes nothing and needs no reboot.
- Run it once in HiDPI. If possible, run it once more after switching to plain 1920x1200, to compare the same load.

From the capture, the root cause can be identified before any driver change:
- XeMTL wait symbols, such as `nvmtl_vk_submit_wait_at` or `drmSyncobjWait`, on WindowServer's display thread.
- CoreDisplay or SkyLight waits.
- The Dock.

## Files

| file | what |
|---|---|
| `capture-hidpi.sh` | sudo capture, read-only (above) |
| `tools/tlclass.py` | timeline summary plus a slow-frame cause per frame: `python3 -I tools/tlclass.py <timeline.txt>` |
| `tools/copybench.c` | movnti copy benchmark: `clang -O2 -o /tmp/cpb copybench.c && /tmp/cpb 36864000` |
| `evidence/timeline-tile4-mc*.txt` | Mission Control timelines, Tile4 zero-copy, X11 not engaging |
| `evidence/timeline-linear-x11-mc.txt`, `x11-linear-x11-mc.txt` | linear A/B with X11/X12 engaged |
| `evidence/gt-*.txt`, `gpu-sensors-mc.txt` | GT act/req, utilisation, package temperature, PL4 limit |

Rollback: nothing to roll back. No setting, kext, NVRAM or OCBOOT file was changed. The `/private/tmp/xemtl-no-tile4` flag was set for about 15 s during the A/B and then removed. `debug.xegfxaccel_iop_xe_tile4_plane` was back at 1 afterwards.
