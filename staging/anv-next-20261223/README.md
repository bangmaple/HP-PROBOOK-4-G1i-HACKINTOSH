# ANV v4 (2026-12-23): v3 plus 63 upstream Mesa 26.3 fixes

STAGED, NOT INSTALLED. Correctness update. No visible bug on this machine has been traced to any of these fixes, and no speed gain was measured.

| | sha256 |
|---|---|
| new `lib/libvulkan_intel_perf.dylib` | 794086e570adde399f1d32a966d0128237b217f33890dcf7218a44ebed9f043c |
| expected installed (v3) | e0de21303ae03d7f57aace52606c781e5777331c12090b29f8a1b2ce2344b36f |

## Scope
- Replaces one file: `/Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`. Only apps in `icd-perf-apps` (Google Chrome) load it.
- WindowServer and all other apps use `libvulkan_intel.dylib` (5e8680b7, third-party v1.0.0 build). We do not have the source of that exact build, so it is not updated here and still lacks these fixes.

## Source
- Base: Mesa bffd91947efc1932da99aca69fc540d6d4201b0c (2026-10-10) + our 19 patches (xegfx-anv-patches `mesa/patches`).
- `patches/20-anv-next-20261223.patch` goes on top (`patch -p2 -F0` inside the `mesa` tree). `patches/PICKS.txt`: commit on the 26.3 branch, main-branch id, subject.
- 60 commits merged cleanly with git; 3 were ported by hand (e7e9f7c3, 69ff53a2, 93af09e9) because our patch 15 renamed variables there.
- Build: `make-tree.sh`, apply patch 20, then `build-mesa-perf.sh <tree> <build> <out> /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib`.

## The three fixes named by the earlier audit: none ported
- baf951f1 (missing stall): the flag it tests is set only under `#if GFX_VER >= 20` (genX_cmd_buffer.c:5774). Arrow Lake is 12.5.
- a94d9f9c (cache invalidation): code is `#if GFX_VER >= 20`, and it repairs a commit newer than our base.
- 0d6029ef (display tile padding): concerns a Linux dma-buf size check with the xe kernel driver. It raises the size an image needs, which might break IOSurface imports (not tested).

## Most relevant fixes included (bug present in our v3 source)
- b7912be8: render-target change without a shader change skipped the render-target write flush check.
- 93af09e9: on 12.5, pixel-shader "has UAV" state was not updated when only the occlusion-query state changed.
- 1385b441, e0ef5f76: query availability/reset ordering.
- fa892c56: GPU address range freed with a different size than allocated when the kernel rounds a buffer up.
- 51f9263f, bece4498, 2c127d0d, a1c98aad: wrong code from the accumulator (multiply-add) pass, which v3 runs.
- 588d66c2, 0ad0a666, bbcfc4e6, 7681e3f4: 16-bit constants, CSEL immediates, instruction compaction.
- The rest are NIR/SPIR-V fixes: constant folding, range analysis, loops, memory model.

## Tested (2026-12-23)
- Rebuilding unmodified v3 gives e0de2130 byte for byte, so only the fixes differ. v4 built from two trees gives the same hash.
- Mesa unit tests: 13 of 13 suites pass (6190 NIR tests, 383 Intel compiler tests). anv_tests and anv_slab_bo_test do not build on macOS, with or without the fixes.
- `pretest`: 13 of 13 checks pass on the GPU, off-screen, with the loaded library path checked. `tools/fixtest` is new and also passes on v3, so it shows no regression but does not reproduce a bug.
- Speed, drawbench, 16 interleaved pairs in each of 3 modes: no measurable difference.
- Install, refusal, rollback after a failed test and restore: tested on copies in a temporary folder.

## Not tested
Chrome itself, long use, sleep/wake, video playback, the real install.

## Use
    bash ~/hackintosh/usb/anv-next-20261223/install-anv-next.sh pretest
    sudo bash ~/hackintosh/usb/anv-next-20261223/install-anv-next.sh install
Then quit Chrome completely (Cmd-Q) and reopen it. No reboot or logout. Check `chrome://gpu`, a WebGL page, gemini.google.com, a video, and scrolling. The first launch recompiles shaders because the cache key changes.

## Roll back
    sudo bash ~/hackintosh/usb/anv-next-20261223/install-anv-next.sh restore
Then quit and reopen Chrome. For one launch without this library:
`open -a "Google Chrome" --env XEMTL_ICD_LIB=/Library/GPUBundles/xemtl/libvulkan_intel.dylib`

## If the screen or login fails
WindowServer does not load this file, so it should not be the cause. A Chrome GPU hang could still disturb the desktop, because the GPU is shared.
If login works, do not open Chrome and run the restore line. If WindowServer does not start, pick "OpenCore SAFE (HP)" (\EFI\OCSAFE) at boot, run the restore line and reboot. Without the script:
    sudo cp -p /var/db/hp-anv-next/libvulkan_intel_perf.dylib.v3 /Library/GPUBundles/xemtl/libvulkan_intel_perf.dylib
