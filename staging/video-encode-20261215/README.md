# IntelXe VideoToolbox hardware encode (Arc 140T, ARL-H 8086:7D51, macOS 26.7.3)

This stage adds H.264, HEVC Main/Main10 and, as an opt-in, AV1 hardware encoders to VideoToolbox. They show up as
`hw=1` with rating 1000, so `RequireHardwareAcceleratedVideoEncoder` works and VideoToolbox picks them by default.
HEVC-with-alpha (`muxa`) is not included: it needs a second, alpha-layer encode per frame, so it is not a small addition.

**Do not install or test anything here until the idr-fixed XeGfx core (`usb/arc-xegfx/video/core-idrfix`) is
installed and booted.** Both `install-venc.sh` and `run-e2e.sh` refuse to run on the 12-15 core
(UUID `AF2D83F0-2B85-34BE-8697-674962062233`).

## Root cause: why encode was software-only

1. The installed ANV (`/Library/GPUBundles/xemtl/libvulkan_intel.dylib`, Arc140T stack v1.0.0) was built
   without `h264enc`/`h265enc`/`av1enc`. ThinkBook patch 0031 auto-enables only decode on macOS. So the device
   exposes no `VK_KHR_video_encode_*` extension (proven: probe with the system ANV, even with `ANV_DEBUG=video-encode`,
   shows 0 encoders).
2. Nothing registers encoders with VideoToolbox. The igmd `libintelxevenc` is not installed, and nothing loads it.

## What was built (all reproducible: two clean builds give identical sha256)

| file | sha256 | what it is |
|---|---|---|
| `lib/libvulkan_intel_venc.dylib` | `f3a0aeaa…01ab` | A separate, encode-only ANV. The system ANV, WindowServer, XeMTL and the decoders are untouched. Base: Mesa `bffd91947efc` plus the exact patch series of the installed lib (NvGfx 5a19a73 macos/xegfx, AW 0033, TB 0025/0027/0031, Arc ws-diskcache). Added on top: igmd 0004 internal-shaders stub, the encode auto-enable (`local-venc.patch`), upstream encode fixes 1ec6fea5/b88f9501/48776e71 (HEVC BRC), 246eb5bb (H.264 intra row store) and 575c685f (HEVC 10-bit P010). Built with `-Dvideo-codecs=…,h264enc,h265enc,av1enc`. Unimplemented entrypoints are NULL-bound at link time (0 flat lookups, no LC_RPATH, no build paths). |
| `lib/libintelxevenc.dylib` | `39be6343…291a` | The igmd encoder (`src/vt/venc.diff`). It loads the venc ANV and runs a runtime probe: each codec registers only if its `VK_KHR_video_encode_*` extension, an encode queue with that operation, and `vkGetPhysicalDeviceVideoCapabilities` ≥1080p are all present. H.264 B-frames are capped at 2 (3 gave Apple decoder errors). AV1 also needs the flag `enable-venc-av1`. |
| `lib/libintelxeav1dec.dylib` | `84b93e06…48dd` | The other agent's latest system decoder build, plus `venc_autoreg.c`. Its code (`__text/__cstring/__const`) is identical to `usb/arc-xegfx/video-system/userland` 374d286a, which carries the loader-lock deadlock fix. venc_autoreg is inert unless `/Library/GPUBundles/xemtl/enable-venc` and the encoder files are root-only. It skips WindowServer and VTDecoderXPCService, and it registers on a dispatch queue, never inside dlopen. |
| `lib/libdrm.2.dylib` | `536e644b…f813` | An unchanged copy of the installed libdrm. Only the in-place tests use it (@loader_path); it is not installed. |

Rebuild: `src/make-tree.sh <dir>` recreates the Mesa tree from the pristine archive (sha in `src/downloads.sha256`)
and `src/patches/`. Then run `src/build-mesa-venc.sh <tree> <build> <out>` (it calls `relink-venc.sh`). The VT libs
are built with `src/vt/build-vt.sh` (run from `~/hackintosh/src/video-encode`). Deviations from the installed lib's
build:
- Python 3.12 was built from source (Mesa needs ≥3.10).
- There is no LLVM, so internal shaders are stubbed (`-Dintel-internal-shaders=stub`). That affects only indirect
  draws, query copies, DGC and ASTC emulation; none of them is on the encode path.

## Proven vs speculative

Proven, in-process tests before the 04:51 panic. These used the previous venc build: same patches, but no av1enc
and a different prefix string.
- The venc ANV exposes `VK_KHR_video_encode_h264/h265/queue` on ARL-H. Queue family 1 reports ops `0x7000f`.
  H.264 High and HEVC Main caps are 4096², 16 DPB, rate control CBR/VBR/CQP.
- H.264 (2 B-frames and no reorder) and HEVC (7-B pyramid, no reorder, realtime CBR) decode with 0 errors in Apple's
  software decoder at 640x480, 1366x768, 1080p and 4K. H.264 1080p ~200-240 fps, HEVC ~110-150 fps. Bitrate
  tracks the target after the upstream BRC fixes (HEVC 8M→7.8M, H.264 8M→8.8M on noise).
- HEVC Main10 1080p: PSNR 35.7-60.9 dB (it was garbage before upstream 575c685f).
- The registration gate: the venc ANV registers 2 encoders (HEVC, H.264). The system ANV, the system ANV with
  `ANV_DEBUG=video-encode`, and a missing ANV each register 0.

Proven since then, build only:
- The final ANV build has `VK_KHR_video_encode_av1` compiled in.
- Both the ANV and the VT libs reproduce bit-for-bit.

Not yet run on the GPU (it is blocked until the core fix):
- the final ANV build `f3a0aeaa`;
- AV1 encode in any form;
- the installed auto-registration path.

Speculative:
- **AV1:** Mesa says "AV1 VDEnc encoding is only validated on DG2", and ARL-H's media IP differs. It is gated behind
  `enable-venc-av1` until `run-e2e.sh av1` passes. igmd's AV1 quality patches (0018 quarter-pel, 0041 P vs GPB) target
  the Xe2 path and were not ported.
- **First session in a fresh process:** the encoders register a moment after the process's first Metal device. A
  VTCompressionSession created in that same instant may not see them; later sessions do.

## The 12-15 04:51 kernel panic (`idr_remove: Item 1 not allocated`, `_drm_syncobj_destroy_ioctl`, pid venc_e2e)

- Proven: the process that panicked was `venc_e2e --codec h264 base.mov` with **no `--lib` and no `INTELXE_ANV`**.
  It printed `HW-required session: -12908` and returned. None of this stage's code was loaded: the encoders were not
  registered, the venc ANV was not used, and nothing from this stage was installed. Whatever sent the bad
  `SYNCOBJ_DESTROY` was the system path that VideoToolbox brings in: Metal → XeMTLDriver → system ANV/libdrm, and the
  04:07-installed libintelxeav1dec. The run exited while that path may still have been initializing.
- Proven: the kernel panics on a userland-invalid handle (Linux returns EINVAL). That is the core bug core-idrfix
  addresses.
- Speculative, for the libdrm/XeMTL owners:
  - `xf86drm_xegfx.c drop()` destroys a stale stand-in's syncobj on the entry's saved `drm_fd`, without checking that
    the fd is still the same DRM open. Close the DRM fd, open a new one that gets the same number, and handle N is
    destroyed on the wrong file.
  - Exit-time teardown racing XeMTL/ANV init threads is another candidate.
- Mitigation in this stage's tools: `venc_e2e` brings the Metal device up first and waits 3 s. It never exits right
  after a session call.

## Install (user, sudo; one change per boot)

0. Install core-idrfix (other stage) → reboot.
1. `bash test/run-e2e.sh inproc` (no install, no sudo). It must end with 0 failed.
2. `sudo bash install-venc.sh files` → reboot → `bash test/run-e2e.sh system-off`. The encoders are still off. This
   step also installs the decoder build with the deadlock fix.
3. `sudo bash install-venc.sh flag on` → reboot → `bash test/run-e2e.sh system`. Check H.264/HEVC `hw=1` in
   `vtcheck2 -metal` and in apps such as QuickTime export, ffmpeg `-c:v hevc_videotoolbox` or OBS.
4. Optional: `bash test/run-e2e.sh av1`. Only if it passes: `sudo bash install-venc.sh av1 on` → reboot →
   `run-e2e.sh system`.

`bash install-venc.sh status` shows the state at any time.

## Rollback

- `sudo bash install-venc.sh flag off`: new processes register no encoder. The files stay.
- `sudo bash install-venc.sh --restore`: removes both flags, `libintelxevenc.dylib` and `libvulkan_intel_venc.dylib`,
  and puts the replaced `libintelxeav1dec.dylib` back from `/var/db/hp-xegfx-video-encode/`.
- Per process: `INTELXE_NO_VENC=1`.
- Nothing here touches OCBOOT, config.plist, NVRAM, kexts or the system ANV.
