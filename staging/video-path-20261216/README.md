# video-path-20261216: 4K video lag. XeMTL copies every NV12/P010 frame on the CPU

Staged only. Nothing is installed. One file changes: `/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver`. The change is a 6-byte patch of the installed 11f3e8b3.

## Root cause (proven)
Decoded video frames are multi-plane IOSurfaces. 8-bit video is NV12 '420v' and 10-bit is P010 'x420', from our libintelxeav1dec via the VT pixel-buffer pool. Any Metal client that samples them goes down a slow path. That client is WindowServer when the video is a CoreAnimation layer, and Chrome's GPU process when Chrome composites the video itself. The path:

1. `nvmtl_surface_image_create` (0xa2aa) gives a surface with more than one plane a **private image** ("item 7 ... more than one plane"). Single-plane BGRA surfaces get an image over the surface's own pages instead, with no copy.
2. Each new frame moves the seed, so `-[XeMTLTexture nvmtlSurfaceIn]` re-uploads every plane. It tries `nvmtl_surface_host_xfer` first, which is a GPU copy straight from the surface's pages through the cached host import. **That function refuses any surface with planeCount > 1** (0x301ac `cmp rax,1; ja -> return -1`). Our source tree has the same check: `IOSurfaceGetPlaneCount(r->_surf) > 1`.
3. The fallback `nvmtl_vk_image_write` then does this for **every plane of every frame**: create a new staging BO (`i915_gem_create`), map it (`i915_gem_mmap` ioctl), memcpy the plane, submit, and later free it.

Measurement (`tools/planebench`, a new process on the installed driver, 3840x2160, CPU of the sampling process):

| surface | CPU ms/frame | wall ms/frame |
|---|---|---|
| BGRA (1 plane, control) | 0.11–0.17 | 0.18–0.24 |
| NV12 4K 8-bit | **31–36** | 36–41 |
| P010 4K 10-bit | **74–81** | 80–87 |

So one 4K NV12 stream costs about one full CPU core and caps at about 28 fps. 10-bit costs about 13 fps' worth. That matches the measured frame gap (median 44 ms) and the WindowServer/kernel_task load. Where the time goes (`tools/planebench-nv12-baseline.sample.txt`, 640 samples in surface-in): staging BO create+mmap ioctls 307 (48 %), memmove 224 (35 %), submit 103 (16 %). The per-frame BO create/map/free is also kernel time (page zeroing and wiring), which is the likely source of kernel_task's 65 %.

The async-upload knob (`XEMTL_ASYNC_SURFACE_UPLOAD=1`) does not help. It only removes the GPU wait. Apps already run async, and planebench still pays 31–36 ms. That is why "it was laggy before all" of today's changes (X10/X11/X12, ws-async): this path is older than all of them.

Comparison: on real Macs an IOSurface is GPU memory (IOAccelerator). WindowServer samples the Y and CbCr planes in place and makes no copies.

## Not the cause (checked)
- **Surface cache size and eviction.** The installed binary has 512 slots, LRU over idle entries, and WindowServer keeps idle imports 15 s within a 1 GiB budget (2 s / 192 MiB for other processes; 0xb08ff and 0xb0a28). During playback every cache miss was a new IOSurface ID: misses equal the >= 1 MB imports, 2.4–4 MB average, about 10/s, with `misses on a cached ID with another size 0`. That is churn of new single-plane surfaces, not decoder-pool thrash. Video planes never reach the host-import cache at all (step 2). A bigger cache changes nothing.
- **Decoder.** It decodes on the GPU and GPU-copies into pool IOSurfaces through a per-surface cached import (intelxeav1.c `import_surface`/`gpu_copy`). No CPU copy happens there.
- **This boot's xemtl.log** (WindowServer pid 204) has no "item 7" line, so WindowServer made no planar textures this boot. The video sampled today was composited by Chrome's GPU process (sandboxed, so it cannot log). The patch covers both processes. Why WindowServer used about 86 % CPU in today's playback is **not proven**. Run `capture` (below) to get the WindowServer sample.

## Fix (staged, tested offline only)
`tools/patch_xemtl_planar_host.py` changes 0x301b0 from `ja` to a 6-byte NOP, so multi-plane surfaces also use the GPU host-import copy. The import covers the whole surface. The plane offset is `BaseAddressOfPlane - BaseAddress`. `nvmtl_vk_image_xfer_host` checks it against the import size. If anything refuses (import not possible, bounds), it falls back to today's staged copy. The patcher checks anchor bytes and refuses any other build.

- Base: 11f3e8b31ed057e37b25b20835a406013239bb79d2b98407e2dc7ce670b4c051 (installed)
- Patched and ad-hoc signed: **c666a7c57c365bfba4e1e699c0774002c8b501375f1b47335e822b92efb6f496**. Reproducible: patch, then `codesign -f -s -` on a file named `XeMTLDriver`. Two runs gave the same SHA. The identifier stays the same as the base.
- Expected: NV12 4K about 1 ms instead of 31–36 ms (one GPU buffer-to-image copy, no CPU memcpy, no BO per frame). **Not yet measured with the patched driver.** It cannot be loaded without installing it.
- Not done (bigger, optional): alias each plane image directly onto the surface pages, as single-plane surfaces already do. That would remove the GPU copy too, but it needs an offset-aware alias, which means a larger binary patch.

## Install (one change, this boot)
```
U=~/hackintosh/usb/video-path-20261216/install-video-path.sh
sudo bash $U install    # checks SHAs, backs up to /var/db/hp-xegfx-honor/XeMTLDriver.pre-planar, installs (unlink+new file),
                        # then runs planebench in a NEW process: wrong values -> restores the old driver automatically
# PASS: NV12/P010 lines should now show ~1-3 ms CPU/frame. Then REBOOT (logout does not restart WindowServer).
```
The installer swaps the file by unlink, not in place, so WindowServer and running apps keep the old pages until reboot. The self-test therefore runs before WindowServer ever loads the new driver.

## Test after reboot
1. `bash $U status` should show PATCHED c666a7c5, with WindowServer started after the change.
2. `bash $U test`: NV12/P010 CPU per frame is low and the result is PASS.
3. Play the same 4K video in the same window size. Then run `bash ~/hackintosh/usb/ui-smooth-20261216/install-ui-smooth.sh status` to compare the frame-gap timeline (was median 44.4 ms, p90 53.5), and check WindowServer, Chrome GPU and kernel_task CPU in top.
4. `sudo bash $U capture` during playback: `summary.txt` counts staged-copy (`nvmtl_vk_image_write_region_level_layer`) vs host-xfer samples per process. After the fix, the staged-copy samples should be about 0. Running capture before installing gives the baseline.

## Rollback
`sudo bash $U restore`, then reboot. If WindowServer will not come up, boot the `OpenCore` or `OCSAFE` entry (XeGfx dormant), run the restore line, and reboot into OCXE.

## Risks
- The patch is a new GPU path for planar surfaces: a buffer-to-image copy with a plane offset. Single-plane surfaces have used the same path for weeks. The bounds are checked, so a fault is unlikely. A wrong copy would show as corrupted video colours, and planebench checks for exactly that (corners, last rows, and the changed row of both planes).
- Surface-out for planar surfaces (GPU writing NV12, e.g. encoders) now also goes GPU-direct into the surface pages instead of staged readback. That is the same semantics the single-plane path already uses.

## Files
- `install-video-path.sh`: install / restore / test / status / capture
- `bundle/XeMTLDriver`: patched driver (c666a7c5)
- `tools/patch_xemtl_planar_host.py`: patcher (`--check FILE`)
- `tools/planebench.m`, `tools/planebench`: bench and correctness test. Build: `clang -fobjc-arc -O1 -o planebench planebench.m -framework Metal -framework Foundation -framework IOSurface -framework CoreVideo`
- `tools/planebench-nv12-baseline.sample.txt`: `sample` of the NV12 phase on 11f3e8b3
