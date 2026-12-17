# Hardware JPEG and MPEG-2 decode on the Arc 140T for VideoToolbox (video-jpeg-20261215)

Status: **NOTHING IS INSTALLED.** Everything here is staged. Since the 04:51 panic (another agent's syncobj test), no GPU
work has been submitted from this directory. The live tests are in `tests/run-after-fixed-core.sh`.

## Update 2026-12-15 ~10:50: fix 1 (MPEG-2 reference slots), tested on the GPU (idrfix core 1E77768F)

- **Integrated hardware test** (coordinator; libxejpegdec 8e5421fb, merged lib 80f0ca25):
  - JPEG: PASSED. vtcheck2 reported "JPEG decode (HW-required): 8/8 frames, decoder HW=YES" with `enable-vt-jpeg`.
  - MPEG-2 `m2test m2-prog-64x64`: frame 2 (the B picture) equalled the forward reference only.
- **Root cause:** MFX_PIPE_BUF_ADDR reference slot order. iHD's enum is 0 = forward top, 1 = backward top, 2 = forward
  bottom, 3 = backward bottom. 8e5421fb used forward top, forward bottom, backward top, backward bottom. So B pictures got
  the forward reference in both directions, and the slots for a P picture's second field were wrong too. Fixed in
  `src/xem2_mpeg2.c`; the new libxejpegdec is e5db6071 (two builds, identical).
- **After the fix (live, this machine):**
  - `m2test`: all 4 streams (progressive I/I/B/P and interlaced I/P field pairs, 64x64 to 1920x1088), every frame max diff 0. 16 submits, 0 failures.
  - `vtjpegtest m2hw` (VT session, RequireHW, HW flag 1): every frame max diff 0.
  - No GPU hang or reset in the kernel log.
  - JPEG unchanged: `xejtest` cam1080 Y 62.33 dB.
- Still untested on MPEG-2: real-world streams (encoder-made DVD/broadcast content with coded residuals, half-pel motion,
  field/frame mixes, user quant matrices). The m2enc streams exercise only DC-only intra, zero-motion not-coded
  prediction, B interpolation, and P field pairs.

## Update 2026-12-15 ~11:35: fix 2 (Apple factory lookup), libxejpegdec dc6ea79e

- **Report from the ProRes agent:** `FigRegistryItemGetFactory(item, 0, ...)` returns NULL until the item's plug-in bundle is loaded; flag 1 loads it.
- **Measured here:** for the items this library hands over to, flag 0 already returns the factory (`build/figlist-load`, GF=0 vs GF=1).
  Those items are `mpeg2`, `jpeg`, `jpeg.applejpeg`, `dmb1` and `dmb1.applejpeg`, all built into VideoToolbox. So the hand-over was not actually broken.
- **Fix anyway, as defence:** `xema_apple_factory` and the hook now fall back to flag 1 when the factory is not yet resolved.
  The exception is `jpeg.ajpeg`, whose stub x86_64 slice fails to load (-12692).
- **New test (live):** `m2enc mpeg1` writes an MPEG-1-syntax stream that the MFX path refuses.
  - Apple's decoder decodes it exactly (`m2ref`).
  - With our decoder registered, the session is handed to Apple's decoder object and every frame matches (`m2handover`, max diff 0).
- **Full GPU suite re-run on the idrfix core with dc6ea79e:** jpeg-raw, jpeg-vt, mpeg2-ref, mpeg2-raw, mpeg2-vt all PASSED (MPEG-2 max diff 0 everywhere).
- The only kernel "reset" line was a USB touchpad port reset, not the GPU.

## Verdict

| Codec | Does the ARL media engine have it? | What was done here |
|---|---|---|
| JPEG / MJPEG (`jpeg`, `dmb1`) | **Yes.** MFX JPEG decode. **Proven on this machine:** bit-accurate against Apple's decoder (pre-panic, raw harness). | VT decoder built. In-process route built and gate-tested. System-wide route built: hook tested offline, core patch staged. GPU path through VT not yet run live. |
| MPEG-2 (`mp2v`) | **Yes.** MFX MPEG-2 VLD (iHD table and MTL SKU). | Decoder written from the iHD sources. Fix 1 decodes all synthetic test streams bit-exactly on the GPU, raw and through VT (see the update above). Not yet tested on real streams. |
| VC-1 | **No.** Removed from MTL/ARL. | Nothing. macOS also has no VC-1 decoder at all. |
| ProRes | **No.** Not an Intel media engine codec. | Nothing. |
| MPEG-4 Part 2 (`mp4v`) | **No.** Not an Intel media engine codec. | Nothing. |

**Worth it?** JPEG has one real-world beneficiary: USB webcam MJPEG in every video-call app. ImageIO gains nothing.
MPEG-2 has little value (DVD/broadcast files). Both are opt-in, and both are gated so that Apple's software decoder is
always the fallback.

## Root cause of `JPEG decode (HW-required): session FAIL -12906`

There is no hardware JPEG VideoToolbox decoder for Intel. That is true on real Intel Macs as well. All of the following
were proven on this machine (25G342):

- **VideoToolbox decoder list** (`probes/declist.c`):
  - `jpeg` has `videodecoder.jpeg` (rating -30) and `jpeg.applejpeg` (-20). Both have IsHardwareAccelerated = 0.
  - `dmb1` is the same.
  - There is no `jpeg.gva` ID anywhere in VideoToolbox.
- **Apple's hardware JPEG item is a stub on x86.** `JPEGVideoDecoder.bundle` declares `jpeg.ajpeg`:
  - codec types `jpeg` and `dmb1`, `VTIsHardwareAccelerated`
  - `CMDependencies` = IORegistryRequiredKey `AppleJPEGNumCores` (Apple-silicon JPEG engine)
  - Its x86_64 slice has an **empty `__text`** and no factory symbol, so it can never work on Intel.
- **On real Intel Macs, hardware JPEG is used only by `UVCFrameProcessor`** (webcam MJPEG):
  - It calls AppleGVA `AVFJPG_*` (`UVCFrameProcessorMJPEGDecodeGVA`), and falls back with "GVA Decoding failed, switch to VT Decoding".
  - A dyld shared cache scan shows no other consumer.
  - ImageIO JPEG on Intel is software AppleJPEG. Its hardware path (CMPhoto/AppleJPEGDriver) is Apple-silicon only.
- **Vulkan Video has no JPEG**, so Mesa anv cannot provide one.

## Research (cited)

- **iHD (intel/media-driver), commit 520dc026, cloned to `~/hackintosh/downloads/media-driver-20261215/md`:**
  - <https://github.com/intel/media-driver> README codec table. Column "MTLx" (MTL, ARL-S/H) shows:
    - JPEG **D/E**
    - MPEG-2 **D**
    - VC-1 empty (VC-1 decode only goes up to DG1/TGL)
    - no ProRes or MPEG-4 Part 2 row
    - no prores/mpeg4 source file in the whole tree
  - `media_softlet/linux/Xe_M_plus/ddi/media_sku_wa_mtl.cpp`: `jpegDecoding = 1`, `mpeg2Decoding = 1`, `vc1Decoding = 0`.
  - `media_softlet/linux/Xe_M_plus/ddi/media_sysinfo_mtl.cpp`: 0x7D51 (this GPU) registered with the ARL info.
  - JPEG command stream: `JpegDecodePicPktM12::Execute`. MPEG-2: `Mpeg2DecodePicPkt`/`Mpeg2DecodeSlcPkt`, `DdiDecodeMpeg2`.
  - Field layouts: `mhw_vdbox_mfx_impl.h` and `mhw_vdbox_mfx_hwcmd_xe_lpm_plus.h`.
- <https://github.com/intel/media-driver/blob/master/docs/media_features.md>: JPEG decode formats (BDW+).
- <https://Phoronix.com/news/Intel-Media-Driver-2024Q1>: iHD 2024Q1 adds Arrow Lake H.
- <https://community.intel.com/t5/Graphics/Hardware-acceleration-on-Intel-Core-Ultra-CPUs/td-p/1612225>: vainfo on Meteor Lake.
- **Command streams used:**
  - Prologue (from ANV gen12): MI_FLUSH_DW, MI_FORCE_WAKEUP, MFX_WAIT.
  - JPEG: MFX_PIPE_MODE_SELECT, SURFACE_STATE, PIPE_BUF_ADDR_STATE, IND_OBJ_BASE_ADDR_STATE, MFX_JPEG_PIC_STATE, QM_STATE ×3, JPEG_HUFF_TABLE_STATE ×2, MFD_JPEG_BSD_OBJECT.
  - MPEG-2: the same front, plus BSP_BUF_BASE_ADDR_STATE, MFX_MPEG2_PIC_STATE, QM_STATE ×2, and one MFD_MPEG2_BSD_OBJECT per slice.
- **Key hardware finding (proven):** MFX output on Xe_LPM+ must be **Tile4** (Tilemode 3). Linear mode writes scrambled data. The CPU detiles the result.

## Real-world benefit (measured)

**Who uses JPEG decode through VideoToolbox?** The HP 5 MP camera is USB 2.0, so 720p and above arrive as MJPEG.
`UVCAssistant` decodes them through VideoToolbox (VTDecoderXPCService), and its logs show:

| Resolution | Average decode latency (software) |
|---|---|
| 1080p | 7–15 ms |
| 720p | 5–6 ms |
| 640x480 | 1 ms |

**Software cost on this machine:**

| Frame | ImageIO CPU per frame | VideoToolbox wall time per frame |
|---|---|---|
| 1080p | 19.6 ms | 8.9 ms |
| 2560x1920 | 42 ms | 20.4 ms |

That is about 0.2–0.25 of a core at 1080p30, and 0.4–0.6 of a core at 2560x1920@30.

**MFX hardware (raw harness, pre-panic):**

| Frame | Wall time | CPU |
|---|---|---|
| 1080p 4:2:2 | 1.1–2.2 ms | 0.7–0.9 ms |
| 2560x1920 | 2.6–4.3 ms | 1.7 ms |
| 640x480 | 0.36–1.15 ms | – |

The CPU figure includes the write-combined readback and detile.

ImageIO and Photos gain nothing. ImageIO never routes JPEG through VideoToolbox on Intel.

MPEG-2: no measurement, because there is no ffmpeg here. Apple's software MPEG-2 is cheap, so expect a small gain.

## What was built

All of it is in this directory. `sh build.sh` and `sh build-attach-lib.sh` were each built twice with identical output.
Hashes are in `SHA256SUMS`:

```
dc6ea79e72d44fea8707ac2a334538016e1a81779c226308382ad52d55e01c33  build/libxejpegdec.dylib        (JPEG + MPEG-2 VT decoders, attach; fix 2)
8285f0d4badd7700156385b36159a03cd7daa65f52dd30811470ed025ed10a0a  build/libintelxeav1dec.dylib     (video-system fix-1 sources + attach patch)
d592e7e3a0dfa31e3ad062d90a8974aa0ee04a17382b606e539edea98c520550  build/vtjpegtest                 (VT harness)
5507f4e9104840dacb0b7579794dda2ae720e342109b7af08b9ef13a40316a49  build/xejtest                    (raw MFX JPEG harness)
f3e7293f7e71810b41515ca7abe88246ae256a252fb4518eaa7fb4e1cab056c7  build/m2test                     (raw MFX MPEG-2 harness)
ed0cf02960e3c6bd08a6d940dee4f616463d9989038867cab049957972edf623  patches/libintelxeav1dec-attach.patch
edbad6012e6b46898e556b7661b142ecdd63daa9153af36b77ca983ded5853fc  patches/xegfx-core-applejpeg-key.patch
```

### Sources (`src/`)

- **`xej_drm.c`**: minimal i915-uAPI client on XeGfx's `renderD128`.
  - Uses GEM_CREATE, MMAP_OFFSET, a context on a VIDEO engine, softpinned EXECBUFFER2 and GEM_WAIT.
  - **No syncobjs.**
- **`xej_jpeg.c`**: baseline JPEG parser and MFX batch. Covers 4:2:0 and 4:2:2 H2V1 with 3 components, restart markers, and streams without DHT (MJPEG).
- **`xej_vtdec.c`**: VT decoder for `jpeg` and `dmb1`.
  - The factory refuses if the device or a built-in self-test frame fails, and VT then uses Apple's decoder.
  - Frames the hardware path does not cover go to ImageIO.
  - After 8 hardware failures the hardware path is switched off for the process.
- **`xem2_mpeg2.c`, `xem2_vtdec.c`**: MPEG-2 decoder for `mp2v`.
  - Covers Main/Simple profile, 4:2:0, up to 2048, frame and field pictures, I/P/B, and quant-matrix extensions.
  - Streams it does not cover go to **Apple's own MPEG-2 decoder object**, as does any hardware failure: MPEG-1, 4:2:2, scalable streams, size changes.
  - Damaged or reference-less pictures (open GOP after a seek) give one frame error.
  - Error concealment is not implemented.
- **`xe_media_attach.c`**: `XeMedia_Attach()`.
  - **In VTDecoderXPCService:** points CoreMedia registry items at our factories, using the technique already proven by `xe_vtoop_hook.c`:
    - `jpeg.ajpeg` (flag `enable-vt-jpeg`)
    - optionally Apple's software JPEG items (flag `enable-vt-jpeg-swslots`)
    - `mpeg2` (flag `enable-vt-mpeg2`)
  - **Elsewhere:** in-process registrations.
  - It never calls VideoToolbox inside `dlopen`, which avoids the 04:51 deadlock class.

### Patches (`patches/`, not applied anywhere)

- **`libintelxeav1dec-attach.patch`**
  - Against the video-system fixed `xe_vtoop_hook.c`. Built as `build/libintelxeav1dec.dylib`.
  - When `/Library/GPUBundles/xemtl/libxejpegdec.dylib` and a flag file are installed root-owned, it dlopens the library on a queue and calls `XeMedia_Attach`.
  - With neither installed it behaves exactly like 374d286a. The decoder sources are byte-identical to the video-system copy.
- **`xegfx-core-applejpeg-key.patch`**
  - Against `idrfix/NvGfx-idrfix` `xg_kext.cpp`.
  - With NVRAM `xegfx-vt-jpeg=1`, the existing VT nub also carries `AppleJPEGNumCores`. That makes Apple's hardware item `jpeg.ajpeg` eligible in every client (VTIsHardwareDecodeSupported('jpeg') = YES), and VTDecoderXPCService serves it with the MFX.
  - No x86_64 framework reads this key (0 occurrences in the x86_64 dyld shared cache).
  - **Not built.** The core belongs to the core/idrfix owner.

### Test data and tools

- **`testdata/`**:
  - JPEG vectors, including camera-like 4:2:2 at 1080p and 2560x1920, odd sizes, and restart intervals.
  - `m2-*.m2v` MPEG-2 streams from `probes/m2enc.c`. Each has exact expected pictures (`.expect.nv12`) and a sample table (`.idx`).
- **`probes/`**:
  - `figlist.c`: read-only registry listing.
  - `m2parse.c`: offline parser test.
  - plus the earlier probes.

## Proven vs speculative

**Proven (on this machine):**

- **Raw MFX JPEG decode (pre-panic, `xejtest`):** bit-accurate against Apple's software decode. All of these MATCH:

  | Vector | Y PSNR | CbCr PSNR |
  |---|---|---|
  | 640x480 4:2:0 | 60.9 dB | 63.4 dB |
  | 1080p 4:2:2 (with and without DHT, with and without restart) | 62–63 dB | 43 dB |
  | 2560x1920 | 62.3 dB | – |
  | 1001x751 | 61.7 dB | – |
  | 33x17 | 66.6 dB | – |
  | 1280x720 q50 | 65.7 dB | – |
  | ImageIO-made files | ≈60 dB | – |

  - The 4:2:2 CbCr figure only reflects 4:2:2-to-4:2:0 resampling. Luma max diff is 1.
  - No GPU faults were logged.
- **Hardware support in the tables:** iHD lists JPEG and MPEG-2 decode on MTL/ARL, and not VC-1 (see the research section). No Intel ProRes or MPEG-4 Part 2 decode exists.
- **Root cause** as described above:
  - no Intel hardware JPEG VideoToolbox decoder
  - `jpeg.ajpeg` x86_64 slice is a stub
  - `AppleJPEGNumCores` is absent from the x86_64 dyld cache
- **Gating (`vtjpegtest gate`, `gate2`, 05:28, after fixed userland 374d286a was installed):**
  - With no flag file, nothing registers.
  - With a forced registration and an unusable device, our factory refuses, and VideoToolbox answers with Apple's decoder: frames OK, HW flag 0, our decoder decoded 0 frames.
- **Registry takeover (`vtjpegtest hook`, offline, this process only):**
  - Writes to `jpeg.ajpeg` (the stub item) and `mpeg2` stick.
  - Apple's original MPEG-2 factory stays reachable for hand-over.
- **Test streams (`vtjpegtest m2ref`):** Apple's software MPEG-2 decoder decodes all four streams to exactly the expected pictures (max diff 0):
  - progressive I, I, B (interpolated), P
  - interlaced I and P field pairs, 64x64 to 1920x1088

  This validates the streams independently of my own parser.
- **Parser (`m2parse`):** finds every picture and slice in those streams.
- **Reproducibility:** `build.sh` and `build-attach-lib.sh` produce identical bytes on rebuild.

**Speculative or untested (needs the fixed core, then `tests/run-after-fixed-core.sh`):**

- Everything that submits work through the new code paths:
  - the JPEG decoder through VideoToolbox (`vtjpegtest hw`)
  - **all MPEG-2 GPU decode** (`m2test`, `vtjpegtest m2hw`). The MFX MPEG-2 command stream has never been submitted, and MPEG-2 field pictures and B/P reference handling follow iHD but are unverified.
  - the ImageIO fallback inside the JPEG decoder
- Out-of-process behaviour in a real VTDecoderXPCService:
  - the attach patch
  - item takeover timing (as with AVD, a fresh service's first session may still get Apple's decoder)
  - whether clients run `jpeg.ajpeg` out-of-process
  - whether UVCAssistant's sandbox can read `AppleJPEGNumCores`
- The core patch (not built).
- Webcam CPU savings in practice. The figures above are estimates from software cost minus measured hardware cost.

## Install (only after the idr-fixed core is in and `tests/run-after-fixed-core.sh` passes; one change per boot)

Precondition: video-system fix-1 userland (374d286a, in place since about 05:25) and the idr-fixed core. Then:

```
sh ~/hackintosh/usb/video-jpeg-20261215/tests/run-after-fixed-core.sh
```

Every stage must pass. The order is: pre, jpeg-raw, jpeg-vt, mpeg2-ref, mpeg2-raw, mpeg2-vt. Each stage prints the
kernel log, and you stop at the first failure.

1. **Libraries, inert:**
   ```
   sudo install -o root -g wheel -m 755 ~/hackintosh/usb/video-jpeg-20261215/build/libxejpegdec.dylib /Library/GPUBundles/xemtl/libxejpegdec.dylib
   sudo install -o root -g wheel -m 755 ~/hackintosh/usb/video-jpeg-20261215/build/libintelxeav1dec.dylib /Library/GPUBundles/xemtl/libintelxeav1dec.dylib
   ```
   Then reboot, or run `killall VTDecoderXPCService` as your user. With no flag file this behaves exactly like 374d286a.
   Run vtcheck2: H.264/HEVC/VP9/AV1 must be unchanged.
2. **JPEG in-process:** `sudo touch /Library/GPUBundles/xemtl/enable-vt-jpeg`. Metal apps now get the MFX JPEG decoder.
   VTDecoderXPCService also points `jpeg.ajpeg` at it, but clients only pick that item after step 3.
3. **JPEG system-wide (needs a core built with `patches/xegfx-core-applejpeg-key.patch` by the core owner):**
   - Install that core.
   - `sudo nvram xegfx-vt-jpeg=1`, then reboot.
   - Webcam MJPEG and vtcheck2 `JPEG decode (HW-required)` should now use the MFX.
   - Without the core patch, you can do this instead (clients will still report "software"):
     ```
     sudo touch /Library/GPUBundles/xemtl/enable-vt-jpeg-swslots
     ```
4. **MPEG-2 (only if stages mpeg2-raw and mpeg2-vt passed):** `sudo touch /Library/GPUBundles/xemtl/enable-vt-mpeg2`.
   - Note: `vtcheck2` "MPEG-2: no" stays "no". Apple has no hardware MPEG-2 item to borrow, so other processes always see the decoder as software, even though the work runs on the MFX.

## Verification

- **Log:**
  ```
  /usr/bin/log show --last 10m --predicate 'subsystem == "io.hackintosh.xejpeg"'
  ```
  Look for:
  - `registered N JPEG decoders in pid ...`
  - `xemedia: K registry items ... now served by the MFX in pid ... (VTDecoderXPCService)`
  - `MFX JPEG decode ready`
- **vtcheck2:**
  ```
  ~/hackintosh/tools/vtcheck/vtcheck2
  ```
  After step 3, `JPEG decode (HW-required)` should be OK.
- **Webcam:** start FaceTime at 720p or 1080p. VTDecoderXPCService CPU (Activity Monitor) should drop, and the log should show the MFX lines.
- **Kernel:** no `GPU HANG` or reset in `/usr/bin/log show --last 10m --predicate 'process == "kernel"'`.

## Rollback

| Undo | How |
|---|---|
| Fastest, no reboot | `sudo rm /Library/GPUBundles/xemtl/enable-vt-jpeg /Library/GPUBundles/xemtl/enable-vt-jpeg-swslots /Library/GPUBundles/xemtl/enable-vt-mpeg2`, then `killall VTDecoderXPCService` as your user. Metal apps lose the registration at their next launch. |
| Per process, for testing | Environment `XEJPEG_OFF=1` (everything) or `XEMPEG2_OFF=1`. |
| Step 3 | `sudo nvram -d xegfx-vt-jpeg` and reboot. The key is gone; the patched core is otherwise identical. |
| Libraries | Reinstall 374d286a from `~/hackintosh/usb/arc-xegfx/video-system/userland/libintelxeav1dec.dylib`, then `sudo rm /Library/GPUBundles/xemtl/libxejpegdec.dylib`. |

## Safety notes

- After 04:51, no program from this directory has opened `/dev/dri` or submitted GPU work, and none of them ever
  creates or destroys a syncobj. The only live runs after 04:51 were registry-only, or used Apple's software decoders
  through VideoToolbox: `hook`, `gate`, `gate2`, `m2ref`.
- At 05:04 a `gate` run hung in `VTDecompressionSessionCreate`. A `sample` showed the installed 3bf5c726 deadlock in
  `xe_vtoop_init`, as described in video-system's FIX-20261215-vtoop-deadlock.txt. I stopped only my own test process.
  The fix (374d286a) was installed afterwards, and the runs above completed.
- Shared trees were only read. The video-system and core sources are copied under `src/video-system-src-copy`,
  `src/patched` and `src/core-copy`. The iHD clone is an untrusted download in its own directory.
