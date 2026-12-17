# ProRes and MPEG-4 Part 2 as "hardware" VideoToolbox decoders on the Arc 140T (2026-12-15)

**These decoders are not fixed-function hardware decode.** The Arc 140T media engine has no ProRes and no MPEG-4
Part 2 decoder. Intel's media-driver tables and Apple's binaries prove it (see video-jpeg-20261215).
VideoToolbox's "hardware" flag (`VTIsHardwareAccelerated`) here is a label on decoders that run on:

- **ProRes 422 and 4444** (`apco` `apcs` `apcn` `apch` `ap4h` `ap4x`): GPU compute. FFmpeg's ProRes Vulkan hwaccel runs
  the bitstream decode (VLD) and the IDCT as compute shaders on the render GT, through Mesa ANV. The picture is then
  downloaded and repacked on the CPU. Sizes and field layouts that hit an upstream bug go to FFmpeg's CPU decoder
  instead (see below).
- **MPEG-4 Part 2** (`mp4v`: Simple and Advanced Simple, which includes DivX/Xvid-style streams): CPU only. FFmpeg's
  mpeg4 decoder writes straight into IOSurface-backed pixel buffers, so there is no copy. There is no practical GPU path.

**Status: nothing is installed.** Everything here is built twice with identical results, and the in-process plan (`p0`)
passed on this machine on the running core-idrfix (1E77768F). That included GPU compute work, with no kernel
hang/reset/fault messages. Nothing has been tested out of process (VTDecoderXPCService) yet: those are steps p1 to p5.

## Live results after install (2026-12-15, `files` + `enable-vt-mp4v` + `enable-vt-prores`, core 1E77768F)

- **p1** passed: vtcheck2 was identical to p0, and the system path was Apple's. The xevtcompute log guard tripped on the
  test tool's own lines. That was a false positive; `xlog_sys` now excludes the plan's own tools.
- **p2** passed:
  - Every MPEG-4 clip (SP, ASP, interlaced, in-band VOL, 1080p, odd size) decoded in a **Metal client** went to ours:
    HW=YES and bit-exact with FFmpeg.
  - `vtcheck2 -metal`: MPEG-4 YES.
- **p3** passed:
  - `vtcheck2 -metal`: ProRes422 YES.
  - Metal-client ProRes (apch, 4444+alpha, odd size) went to ours: HW=YES, 69.8–79.4 dB vs Apple.
- **Where the decoders reach, proven with `probes/whereis.m`:**
  - **Our code only runs in processes that load XeMTLDriver.** XeMTLDriver loads libintelxeav1dec, and the chain does the
    rest. That happens when the process creates a Metal device, or when VideoToolbox enumerates GPUs for a hardware
    session (a ProRes or HEVC session does that in the client itself).
  - **A process that never touches Metal keeps Apple's MPEG-4 decoder.** Its `mp4v` session runs in a fresh, per-client
    VTDecoderXPCService that never loads libintelxeav1dec, so the software-slot takeover never runs there.
    This is the case the coordinator's plain-process p2 run hit (45.86 dB = Apple's decoder).
  - **One HEVC session first is enough.** After a hardware HEVC session in the same plain process, the following `mp4v`
    session was ours.
  - **This is not a library bug, and the library is unchanged** (43988eb3). Real players (QuickTime/AVPlayer, IINA, VLC,
    browsers' GPU processes where the sandbox allows) create Metal devices.
- **The out-of-process takeovers are opportunistic.** `mp4v` and `enable-vt-prores-swslots` (and, the same way,
  libxejpegdec's MPEG-2/JPEG software slots) only act in VTDecoderXPCService instances that loaded libintelxeav1dec.
  p4 is now informational.
- **The Afterburner item behind the core key (p5) is still untested.** It should behave like the proven AVD items: the
  service sets up a GPU before calling a hardware factory, and the deferred hook ran about 30 ms before the `hvc1`
  factory in the log above. The first session in a brand-new service can still lose that race. A HW-required session
  would then fail where Apple's software decoder would have worked.

## The pieces

| file | sha256 | what |
|---|---|---|
| `lib/libxevtcompute.dylib` | `43988eb3abb698528f8fa44c8cd924851cd4873c0ea77d20a41efab411892ecf` | **New.** The two decoders, the registry takeover and in-process registration (`src/`). FFmpeg 9.0.2 libavcodec/libavutil are linked in statically (LGPL-2.1+; only `prores` + `mpeg4` + `prores_vulkan`). Exactly 7 exported symbols, so it cannot interfere with the shared `libavcodec.63`/`libavutil.61` that the other IntelXe libraries use. 1.2 MB. Depends only on system frameworks. |
| `lib/libintelxeav1dec.dylib` | `0c801aa55e811449174fd190fe985db3cbdc4604c79b9e712149f89cc9e6dfcb` | The integrated 80f0ca25 plus `patches/04-xe_vtoop_hook-compute-attach.patch`, which loads libxevtcompute behind its own flags. Same exports as 80f0ca25. |
| `lib/libintelxeav1dec.80f0ca25.dylib` | `80f0ca25…` | Reference copy of the integrated library, for rollback. |
| `core/XeGfx.kext` | `216c87ee074ca4bbf752a2516d436aeb2c688bf5209a5a0b9476845f83f5317f` (LC_UUID `47C81B70-64A3-344B-A2B1-D3333C69A4CA`) | core-idrfix + patch 03 (= integrated core 0c16a33f) + `patches/05-xegfx-core-afterburner-prores-key.patch`. With NVRAM `xegfx-vt-prores` = 4-byte 1, the VT nub also carries `IOAfterburnerProResDecode`. Without the key it behaves exactly like 0c16a33f. Symbol table, undefined symbols, Info.plist and firmware are identical to 0c16a33f. The only new strings are the key, the NVRAM name and one log line. |

`SHA256SUMS` covers every staged file, and the installer checks it.

## Research (cited)

- **FFmpeg Vulkan compute codecs.**
  - FFmpeg 8.0 "Huffman" (2025-08-22) shipped Vulkan compute-based FFv1 (encode and decode) and ProRes RAW (decode only). At that
    release, ProRes encode and decode were "complete and currently in review".
  - FFmpeg 8.1 "Hoare" (2026-03-16) added "ProRes encoding and decoding, DPX decoding" as Vulkan compute-based codecs.
    Their shaders are compiled at build time, not at run time.
  - Sources:
    - <https://ffmpeg.org/index.html> (news entries)
    - Changelog: <https://git.ffmpeg.org/gitweb/ffmpeg.git/blob/HEAD:/Changelog> (local 9.0.2 copy: "version 8.1: … ProRes Vulkan hwaccel"; "version 8.0: … ProRes RAW Vulkan hwaccel")
- **So upstream has a full ProRes 422/4444 GPU decoder, not just ProRes RAW.**
  - It is `libavcodec/vulkan_prores.c`, LGPL-2.1-or-later, `AV_CODEC_ID_PRORES`. Source: <https://github.com/FFmpeg/FFmpeg/blob/master/libavcodec/vulkan_prores.c>
  - It has two compute shaders: `vulkan/prores_vld.comp.glsl` (entropy decode) and `vulkan/prores_idct.comp.glsl`.
  - It supports 422/444, alpha and interlaced frames.
- **The local stack.**
  - `~/hackintosh/src/video-encode/ffbuild` is FFmpeg 9.0.2, which contains these files. It was configured with only the
    av1/h264/hevc/vp9 decoders and their video hwaccels.
  - The installed `/Library/GPUBundles/xemtl/libavcodec.63` therefore has **no** ProRes or mpeg4 decoder, and it was
    left untouched.
  - This bundle builds its own static FFmpeg from the same tarball (sha256 `8c385028…`). The shaders are compiled with
    glslang 16.7.0, built from source (commit `d1af4663`), because no GLSL compiler was installed.
- **Apple.**
  - `AppleProResHWDecoder.bundle` (`appleproreshw`, `IOProResHWDecode`) is arm64e only.
  - `AppleAfterburnerProResDecoder.bundle` (`prores.afterburner`) **has a real x86_64 slice**: `VTIsHardwareAccelerated`,
    rating 1000, ProRes 422/4444 and RAW, `CMDependencies` = IORegistryRequiredKey `IOAfterburnerProResDecode`.
  - `AppleMP4V.bundle` (`mp4v`) is software. No Apple item anywhere declares a hardware `mp4v` decoder.

## Results of p0 (in-process, this machine, 2026-12-15)

Clips were made locally:

- ProRes: Apple's own encoder through AVAssetWriter (`test/mkprores.m`, all six profiles, alpha, odd sizes, 4K).
- Interlaced ProRes and MPEG-4: FFmpeg's encoders, written by AVAssetWriter in passthrough (`test/ffclip.m`). The MPEG-4
  clips cover SP, ASP (2 B-frames, qpel, 4MV), interlaced, in-band VOL without esds, 1080p, and 638x358.

Each clip is decoded through VideoToolbox twice and compared frame by frame (`test/xeccheck.m`):

- **ours**: registered in the test process with the hardware flag; the session requires hardware.
- **reference**: Apple's software decoder (or FFmpeg's own decoder where Apple cannot decode the stream).

| stream | ours (path) | vs reference |
|---|---|---|
| ProRes 422 Proxy/LT/422/HQ 1080p, 4K HQ | GPU (Vulkan compute) | Apple: 68.5–72.8 dB, max error 1 LSB at 10 bits. Not bit-exact: the IDCTs differ. FFmpeg's CPU decoder gives the same figures. |
| ProRes 4444 / 4444 XQ 1080p, with and without alpha | GPU | Apple: Y'CbCr 79.3–79.4 dB, alpha 80.0 dB (y416) |
| 576i ProRes HQ (interlaced) | GPU | Apple: 77.1 dB |
| 1001x563, 1278x718 + alpha, 1080i | CPU (size gate) | Apple: 69.8 / 78.7 / 73.1 dB |
| MPEG-4 SP, ASP, ASP interlaced, in-band VOL, 1080p ASP, 638x358 | CPU, zero-copy | FFmpeg reference: **bit-exact, every frame** |
| MPEG-4 SP 576p | CPU | Apple: 45.9–64 dB (max error 20 levels). FFmpeg's own decoder is bit-exact with ours. The difference is Apple's IDCT/post-processing: I-frames already differ by about 46 dB, and there is no drift. |
| Hand-over (forced) | Apple's decoder inside ours | bit-exact with Apple (ProRes 422, 4444+alpha, MPEG-4) |

### Other findings, all proven here

- **Upstream bug: the ProRes Vulkan hwaccel decodes partial macroblocks wrongly.**
  - Measured on 1278x720, 1280x718, 1001x563, 1288x720 (chroma), 1080i and 486i: 34–45 dB, with errors up to half the
    range.
  - Every size with width % 16 == 0 and picture (or, for interlaced, field) height % 8 == 0 matched.
  - The decoder therefore uses the GPU only for those sizes, and FFmpeg's CPU decoder for everything else (`gpu_safe()`).
  - 1080i60/50 ProRes therefore decodes on the CPU. `XEPRORES_GPU_ANY_SIZE=1` overrides the gate (tests only).
- **Performance: honest numbers. The GPU path is SLOWER than the CPU here.**

  ProRes 422 HQ:

  | | 1080p | 4K |
  |---|---|---|
  | GPU path | 66 fps (decode 6.7 ms + download 2.9 ms + repack 4.6 ms per frame; CPU about 10.6 ms per frame) | 20–22 fps |
  | libavcodec CPU path (16 slice threads) | 156–162 fps (CPU about 30 ms per frame) | 40 fps |
  | Apple's software decoder (in VTDecoderXPCService) | 290 fps | 86 fps |

  Flag `enable-vt-prores-cpu` (or `XEPRORES_CPU=1` per process) picks the CPU path. A GPU-side repack straight into the
  IOSurface, plus a deferred download, would remove about 7 ms of CPU per frame. Not done.
- **MPEG-4**
  - ASP: 1080p 169–180 fps, 576p about 800 fps; SP 576p about 1070 fps; single thread.
  - Apple's decoder **refuses** ASP (session create -8969) and in-band-VOL streams (-12909). Ours decodes both.
- **Frame threading for MPEG-4 is off.** VideoToolbox (26.7.3) never called our decoder's `FinishDelayedFrames`
  (traced). Pictures that frame threads held back were therefore never emitted, and
  `VTDecompressionSessionWaitForAsynchronousFrames` hung (the test was killed). The default mode answers every sample
  before `DecodeFrame` returns, in decode order, as Apple's decoders do. `XEMP4V_THREADS=1` keeps the experimental mode
  for tests. "Multi-threaded CPU" was therefore not delivered: one core already exceeds real time.
- **Apple's Afterburner factory without a card fails cleanly.** `Afterburner_VTDecoder_CreateInstance('apcn')` returns 45
  ("No matching drivers found") and no object (`probes/abprobe.c`). The core key is therefore safe even without our hook:
  VideoToolbox moves on to Apple's software ProRes decoder.
- **Registry factories are lazy.**
  - In a client, `FigRegistryItemGetFactory(item, 0, …)` returns NULL until the bundle is loaded; flag 1 loads it
    (`probes/figlist-load.c`).
  - This library loads Apple's bundle before it takes an item over, so refusals and hand-overs reach Apple's real
    factory.
  - **Note for libxejpegdec:** its `xema_apple_factory`/hook use flag 0. Its MPEG-2 hand-over to Apple can therefore
    find NULL ("not available") when Apple's MPEG-2 bundle was not loaded yet. Same fix: flag 1.

## Making `VTIsHardwareDecodeSupported` say YES

| | how | where it works | feasible? |
|---|---|---|---|
| ProRes, in Metal processes | in-process `VTRegisterVideoDecoderWithInfo` with `VTIsHardwareAccelerated` (flag `enable-vt-prores`) | apps that create a Metal device (XeMTLDriver loads libintelxeav1dec); `vtcheck2 -metal` | yes; p0 shows it in-process |
| ProRes, every process | core key `IOAfterburnerProResDecode` on the existing VT nub (NVRAM `xegfx-vt-prores`). That makes Apple's own x86_64 HW item `prores.afterburner` eligible in every client, as `AppleJPEGNumCores` does for JPEG and `IOAVD*DecodeCapabilities` (proven) do for AVD. The item runs in VTDecoderXPCService, where libxevtcompute points its factory at our decoder. | plain `vtcheck2`, Safari, QuickTime, AVFoundation | yes, safe (Apple's factory fails cleanly without us). **Not yet tested live** (p5). |
| MPEG-4, in Metal processes | in-process registration (flag `enable-vt-mp4v`) | `vtcheck2 -metal` | yes |
| MPEG-4, every process | **not feasible safely.** No Apple item lists `mp4v` as hardware. A third-party bundle in `/Library/Video/Plug-Ins` is rejected (Apple-anchor check). Changing a client's registry would need code in every client process. Out of process, `mp4v` is still served by our decoder (Apple's software slot is taken over), but it is reported as software. | n/a | no (documented) |

## Switches

Each flag file counts only if it is root-owned, a regular file, not group/other-writable, and inside the root-owned
`/Library/GPUBundles/xemtl`.

| flag file | needs | per-process kill switch | effect |
|---|---|---|---|
| `enable-vt-prores` | `files` | `XEPRORES_OFF=1`, `XECOMPUTE_OFF=1` | Metal clients: in-process HW-flagged ProRes decoder. VTDecoderXPCService: takes over `prores.afterburner`, which only matters together with the core key. |
| `enable-vt-prores-swslots` | `enable-vt-prores` | same | VTDecoderXPCService also takes over Apple's software ProRes item: GPU decode for everyone, reported as software. |
| `enable-vt-prores-cpu` | `enable-vt-prores` | (`XEPRORES_CPU=1` forces it per process) | libavcodec CPU ProRes instead of the GPU (faster on this machine). |
| `enable-vt-mp4v` | `files` | `XEMP4V_OFF=1`, `XECOMPUTE_OFF=1` | Metal clients: in-process HW-flagged MPEG-4 decoder. VTDecoderXPCService: takes over Apple's `mp4v` item. |
| NVRAM `xegfx-vt-prores` = 4-byte 1 | this bundle's core, VT nub (`xegfx-vt-oop`) | none (kernel) | The VT nub carries `IOAfterburnerProResDecode`, so ProRes is "hardware" system-wide. |

Behaviour that holds in every configuration:

- **No flag:** libxevtcompute is never loaded (gatetest 52/52, loadtest).
- **Never loaded in** WindowServer.
- **Every refusal falls back to Apple:**
  - codec types we do not take (ProRes RAW, MPEG-1/2 in `mp4v` with esds OTI ≠ 0x20, MPEG-4 profiles other than
    SP/ASP, non-rectangular shape, non-4:2:0);
  - a failing first MPEG-4 picture, or 8 failing pictures in a row;
  - a ProRes frame libavcodec cannot decode.
  - In each case the session goes to Apple's decoder: the original factory, or Apple's decoder object created and
    driven inside ours.
- **GPU failures:** after 4 in a process, the GPU is no longer used in that process.

## Install (the user, one change per step)

Prerequisites:

- The integrated bundle's `files` are installed (`libintelxeav1dec` 80f0ca25).
- The running core is core-idrfix, the integrated core, or this bundle's core.

Library and flag steps need no reboot. After each one, `killall VTDecoderXPCService` (the plan does this) and relaunch
the app.

```
cd ~/hackintosh/usb/video-prores-mp4v-20261215
bash test/run-plan.sh p0                              # in-process; already PASSED here (build/p0-run/p0.txt)
sudo bash install-video-prores-mp4v.sh files          # inert: flags off
bash test/run-plan.sh p1                              # vtcheck2 identical to p0, no xevtcompute log, system = Apple
sudo bash install-video-prores-mp4v.sh flag mp4v on
bash test/run-plan.sh p2                              # out-of-process MPEG-4 = ours (bit-exact with FFmpeg); vtcheck2 -metal MPEG-4 YES
sudo bash install-video-prores-mp4v.sh flag prores on
bash test/run-plan.sh p3                              # vtcheck2 -metal ProRes422 YES; system ProRes still Apple's
sudo bash install-video-prores-mp4v.sh flag prores-swslots on      # optional
bash test/run-plan.sh p4                              # system ProRes decoded by ours in VTDecoderXPCService (reported software)
sudo bash install-video-prores-mp4v.sh core           # Aux KC via install-video-system.sh core
sudo bash install-video-prores-mp4v.sh nvram-prores on
# reboot
bash test/run-plan.sh p5                              # nub key; plain vtcheck2 ProRes422 YES; HW-required system decode = ours
```

Optional: `sudo bash install-video-prores-mp4v.sh flag prores-cpu on` gives faster ProRes (CPU instead of compute).

**Interaction with the integrated installer.**

- Its `files` refuses to overwrite 0c801aa5 ("not a known build"). That is safe. To extend it instead, add `0c801aa5…`
  to its `KNOWN_DEC` and the four flags to its `FLAGS`.
- Its `--restore` puts 374d286a back, which has no ProRes/MPEG-4 chain. libxevtcompute and these flags are then inert.
- Its `core-restore` removes this bundle's core.

## Verification

- `bash install-video-prores-mp4v.sh status`
- Log:
  ```
  /usr/bin/log show --last 10m --predicate 'subsystem == "io.hackintosh.xevtcompute"'
  ```
  Expect these lines:
  - `xec: N registry items … served by xevtcompute in pid … (VTDecoderXPCService)`
  - `xeprores: session apch 1920x1080 done: N GPU (Vulkan compute) + M CPU frames …; per frame: decode … ms`
  - `xemp4v: session … done: N pictures (zero-copy IOSurface …)`
  - `xec: Vulkan compute device …`
- Kernel: no `hang|reset|wedged|fault` lines for `sender == "XeGfx"` (the plan checks this after every step).
- `ioreg -w0 -r -n IntelAccelerator -l | grep IOAfterburnerProResDecode` (after p5).

## Rollback (never `install-video-system.sh --off`)

| what | how |
|---|---|
| One feature | `sudo bash install-video-prores-mp4v.sh flag {prores\|prores-swslots\|prores-cpu\|mp4v} off`, then `killall VTDecoderXPCService`. |
| One process | `XECOMPUTE_OFF=1`, `XEPRORES_OFF=1`, `XEMP4V_OFF=1` (`XEPRORES_CPU=1` keeps the decoder on the CPU). |
| Library | `sudo bash install-video-prores-mp4v.sh --restore`: libintelxeav1dec goes back to the integrated 80f0ca25, libxevtcompute is removed, the flags go, `xegfx-vt-prores` is deleted. |
| NVRAM key | `sudo bash install-video-prores-mp4v.sh nvram-prores off`, then reboot. The core is then identical in behaviour to 0c16a33f. |
| Core | `sudo bash install-video-prores-mp4v.sh core-restore [integrated\|idrfix]`, then reboot. |
| A hang | `--restore` + `killall VTDecoderXPCService`. A reboot only if a GPU hang shows in the kernel log. |

## Rebuild (both reproduced twice)

- `sh build-compute-lib.sh build/out1`, then `sh build-compute-lib.sh build/out2`: both give 43988eb3. It builds glslang
  16.7.0 (from the clone, if not built yet) and FFmpeg 9.0.2 static from the tarball. It refuses if the result is not
  LGPL or has no `prores_vulkan`, and it checks that no `/Users` path is in the binary.
- `cd merged && sh build-merged-lib.sh <dir> merged`: 0c801aa5, from two directories. The unpatched copy of the merged
  sources reproduced 80f0ca25 first. Sources: `merged/src` (`xe_vtoop_hook.c.80f0ca25` = before patch 04).
- `bash build-core.sh`: gate first (core-idrfix copy + patch 03 must rebuild 0c16a33f, and it did), then + patch 05
  twice: 216c87ee both times. The marker checks pass.
- `sh test/build-tests.sh`: xeccheck, mkprores, ffclip, vtnative, hooktest, loadtest-compute, gatetest-compute, the probes
  (test FFmpeg build in `~/hackintosh/src/video-prores-mp4v/ff-test`).

Work trees:

- `~/hackintosh/src/video-prores-mp4v/` holds the FFmpeg source copy, glslang build, ff-lib, ff-test, merged and core
  copies, dev clips and the venv.
- The glslang clone is an untrusted download in its own directory: `~/hackintosh/downloads/glslang-16.7.0-20261215`.
- No other agent's tree was edited.

## Proven vs speculative

**Proven (this machine, in-process, running core 1E77768F):**

- the GPU ProRes path decodes all six profiles, alpha and 576i correctly (68–80 dB vs Apple, as close as FFmpeg's CPU
  decoder);
- the size gate catches every case that failed;
- MPEG-4 decode is bit-exact with FFmpeg, including ASP, which Apple's decoder refuses;
- the hand-over to Apple's decoders is bit-exact;
- the registry takeover finds and patches all 3 items (in-process copy);
- the flag gates (52/52);
- no load without flags;
- Apple's Afterburner factory fails cleanly;
- both libraries and the core are reproducible;
- no kernel faults during the GPU runs.

**Speculative or untested:**

- everything out of process (p1–p5);
- that VTDecoderXPCService's sandbox allows the second Vulkan device (very likely: libintelxeav1dec already creates
  one there);
- that the Afterburner item becomes eligible from our nub key (same mechanism as the proven AVD keys and the untested
  JPEG key);
- real-world ProRes (camera files, RAW is not ours) and real DivX/Xvid files (packed B-frames: decoded, but in decode
  order, as for any `mp4v` sample);
- the ProRes GPU path's value: it is slower than the CPU here.
