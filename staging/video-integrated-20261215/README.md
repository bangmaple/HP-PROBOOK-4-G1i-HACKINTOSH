# IntelXe video bundle, integrated (2026-12-15)

This bundle merges three parallel stages into one installable set: the system-wide decoder with the deadlock fix,
hardware encode, and MFX JPEG/MPEG-2. It also adds a core patch for system-wide JPEG.

**Nothing here is installed, and nothing in this bundle has been run on the GPU.** The running core is still the
12-15 build (`AF2D83F0-…`), which has no idr fix. The installer refuses to change anything until core-idrfix
(`1E77768F-…`, already installed on disk) or this bundle's core (`92AAC3DA-…`) is running.

## The pieces

| file | sha256 | what it does |
|---|---|---|
| `lib/libintelxeav1dec.dylib` | `80f0ca2589c543ec8dd43e662c097945da276c43ff6925538413168209e95efa` | **Merged decoder library.** It is video-system 374d286a (IntelXe H.264/HEVC/VP9/AV1 decoders and the VTDecoderXPCService AVD takeover, deadlock fix included), plus `patches/01-venc_autoreg.patch` (encoder registration) and `patches/02-xe_vtoop_hook-media-attach.patch` (loads libxejpegdec). With no flag file it behaves exactly like 374d286a. |
| `lib/libxejpegdec.dylib` | `e5db60713e3636c9fc4b1f205c4ec34e43ad9babe7c7ec18542167cd3319a68d` | MFX JPEG (`jpeg`, `dmb1`) and MPEG-2 (`mp2v`) VideoToolbox decoders. An unchanged copy of video-jpeg-20261215 `build/`. |
| `lib/libintelxevenc.dylib` | `39be6343f1b7965befb8ecc83ec6647659b9fd6ddcf323ac9e349942d2c5291a` | H.264, HEVC and (opt-in) AV1 VideoToolbox encoders. An unchanged copy of video-encode-20261215. |
| `lib/libvulkan_intel_venc.dylib` | `f3a0aeaa3c58b526081ebf8d40743d66f017f6cd5932238f43c3659fd40f01ab` | A separate, encode-only ANV that only libintelxevenc loads. The system ANV is untouched. Unchanged copy. |
| `lib/libintelxeav1dec.374d286a.dylib` | `374d286acd0d81dd9cbfe9bf79fb10decee09a0a3367c314d6792c39dcc5a7c5` | Reference copy of the currently installed library. `--restore` reinstalls it. |
| `core/XeGfx.kext` (`Contents/MacOS/XeGfx`) | `0c16a33f514b948e6359f26230c139e8693f2b0de50928d313dcb7eae2f95e1f` (LC_UUID `92AAC3DA-EB75-3788-A05E-F4FC09B6CE63`) | core-idrfix 6cbf4b1a plus `patches/03-xegfx-core-applejpeg-key.patch`. With NVRAM `xegfx-vt-jpeg` set to 1, the existing VT nub also carries `AppleJPEGNumCores`. That makes Apple's hardware JPEG item `jpeg.ajpeg` eligible in every client, and VTDecoderXPCService then serves it with the MFX. Without the NVRAM key the only difference from 6cbf4b1a is one extra NVRAM read. Info.plist and firmware are byte-identical to core-idrfix. |

Every file is listed in `SHA256SUMS`. The installer checks it before it installs anything.

### Switches

Each switch is independent. A flag file only counts if it is root-owned, a regular file, not group/other-writable,
and sits in the root-owned `/Library/GPUBundles/xemtl`.

| feature | flag file | per-process kill switch | where it acts |
|---|---|---|---|
| H.264 + HEVC encode | `enable-venc` | `INTELXE_NO_VENC=1` | Intel Metal processes that have VideoToolbox loaded. Never WindowServer or VTDecoderXPCService(Zonto). |
| AV1 encode | `enable-venc-av1` (needs `enable-venc`) | `INTELXEVENC_CODECS=hevc,h264` (or `INTELXE_NO_VENC=1`) | Same processes. |
| JPEG/MJPEG decode | `enable-vt-jpeg` | `XEJPEG_OFF=1` (also turns MPEG-2 off) | In-process registration in Metal clients. Points `jpeg.ajpeg` at the MFX inside VTDecoderXPCService. Never WindowServer. |
| JPEG in Apple's software slots | `enable-vt-jpeg-swslots` (needs `enable-vt-jpeg`) | `XEJPEG_OFF=1` | Inside VTDecoderXPCService only. Gives clients the MFX without the core key, but they still report "software". |
| MPEG-2 decode | `enable-vt-mpeg2` | `XEMPEG2_OFF=1` or `XEJPEG_OFF=1` | Same as JPEG. Clients always report "software", because Apple has no hardware MPEG-2 item to borrow. |
| system-wide JPEG "hardware" item | NVRAM `xegfx-vt-jpeg` = 4-byte 1 (needs the new core, `enable-vt-oop` and the VT nub) | none (kernel) | Core: the VT nub carries `AppleJPEGNumCores`. |

The existing switches are unchanged: `enable-vt-oop`, `XE_VTOOP_OFF` and NVRAM `xegfx-vt-oop`.

**NVRAM note.** The JPEG README's `sudo nvram xegfx-vt-jpeg=1` does not work. It stores the ASCII byte `0x31`, and
`xg_nvram_u32` then reads 49, not 1. Use `install-video-integrated.sh nvram-jpeg on`, which writes
`%01%00%00%00`, as the existing `xegfx-vt-oop` setting does.

## Review of the two userland patches (A)

**Loader-lock safety: OK.** Both new constructors only call `getprogname`, `getenv`, `lstat`/`access`, `os_log_create`
and `dlsym(RTLD_DEFAULT)`. Neither calls VideoToolbox, Metal or `dlopen` inside `dlopen`. The library load and its
registration run in a `dispatch_async` block, after the loader lock has been released. This is the same pattern as
the 374d286a fix.

**Independent gates: OK.** `test/gatetest` exercises 31 cases of flag, ownership, symlink, directory, environment and
process name. It compiles the real sources with a mocked file system and mocked `dlopen`. Results:

- Each feature loads only its own library.
- Each kill switch stops only its own feature.
- WindowServer loads nothing.
- With no flag, no `dlopen` happens at all.

**No behaviour change without flags: OK.**

- The base build (the same 374d286a sources and the same recipe) has `__text`, `__cstring` and `__const` identical to
  the installed 374d286a, and the same exports.
- `test/loadtest` shows that the merged library, loaded in a plain process with no flag, maps exactly the same 345
  images as the base build. libxejpegdec, libintelxevenc, the venc ANV, XeMTL and libdrm are not mapped.

**Error paths: OK, as far as static review goes.**

- A missing library, symbol or flag means nothing is registered.
- In the XPC wrappers, a refused or failed factory falls through to Apple's original factory (MPEG-2, software JPEG
  slots). For `jpeg.ajpeg` it returns `kVTCouldNotFindVideoDecoderErr`, and VideoToolbox uses its next decoder.
- The JPEG decoder refuses at factory time if the device or its built-in self-test frame fails. It switches itself off
  after 8 hardware failures.
- The encoders register only codecs that pass the runtime Vulkan probe.

**Changes made during the merge** (each is in the patches):

1. Attach patch: `stat` became `lstat` plus a regular-file check, and the directory must be root-owned (as
   venc_autoreg already did).
2. Attach patch: WindowServer is skipped. Before, the JPEG library was dlopened into WindowServer whenever a flag
   existed.
3. Attach patch: `XEMPEG2_OFF` is checked before loading.
4. venc_autoreg: VTDecoderXPCServiceZonto is skipped, like VTDecoderXPCService.

**Not changed, noted:**

- libintelxevenc honours `INTELXE_ANV` and `INTELXEVENC_CODECS` from the environment. These are test hooks, and they
  only affect the user's own process.
- `XEJPEG_FORCE` and `XEMPEG2_FORCE` only matter to test tools that call `*_Register` directly.

**Reproducibility.**

- `build-merged-lib.sh` gives 80f0ca25 from two different output directories.
- The recipe is video-jpeg's `build-attach-lib.sh`. Run here from a copied tree, that script reproduced 8285f0d4
  bit for bit.
- `otool -L` shows only `/Library/GPUBundles/xemtl/libav*` and system frameworks. The library has no LC_RPATH and
  contains no `/Users` or `/private` strings.

**Not run, on purpose:** `vtoopcheck selftest-hook`. It calls `VTIsHardwareDecodeSupported`, which builds
VideoToolbox's Metal device list (MTLCopyAllDevices → XeMTLDevice → ANV initialisation). That is GPU work on the old
core. It is binary-identical in function to the 4/4 run on 374d286a, and the step-2 test covers it live.

## Core (B)

- An unmodified `cp -Rc` copy of `~/hackintosh/src/idrfix/NvGfx-idrfix` rebuilt to 6cbf4b1a. This is the gate.
- The patched copy (`~/hackintosh/src/video-integrated/NvGfx-idrfix-jpeg`) built twice to 0c16a33f.
- Link, KPI (458 symbols, none new) and shadow checks are OK. `codesign -v` is OK.
- Every `install-video-system.sh core` marker passes: xg_pm v2, panic fix, M1 gate, X1 mirror, V2 nub, and the 4
  firmware files.
- Against 6cbf4b1a, the symbol table is identical and the only new strings are the three from the patch.
- `bash build-core.sh` repeats the whole sequence.

## "decode (any) HW=no" for H.264/HEVC: explained, not a library bug

`~/hackintosh/tools/vtcheck/vtcheck2.c` creates its "any" sessions with
`kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder = kCFBooleanFalse` (`spec(key, hw)` with
`hw = 0`). The SDK header says: *"If set to kCFBooleanFalse, hardware decode will never be used."* So the "any" session
deliberately gets Apple's software decoder, and HW=no is the correct answer. The "any" encode session does the same
with the encoder key, which is why "encode (any)" also reports HW=no.

The log line `IntelXe decoder for hvc1 created in pid N: 0` comes from the **HW-required** session that vtcheck2 runs
just before. `wrap()` logs only the first creation in each process. The decoder answers
`UsingHardwareAcceleratedVideoDecoder` = true through both `CopyProperty` and `CopySupportedPropertyDictionary`, so
there is nothing to fix in the library.

`build/vtcheck2-default` is vtcheck2 with the "any" sessions created with **no** specification (VideoToolbox's
default, hardware allowed), labelled "default". Use it to see what a normal app gets.

The video-system FIX note's expectation "decode (any) … HW=YES" is wrong. Expect HW=YES for "HW-required" (vtcheck2)
and for "default" (vtcheck2-default).

Still open, as before: in a freshly started VTDecoderXPCService, the first session can pick Apple's factory before the
deferred hook has run. That session falls back to software; it does not hang.

## Order and reboots

Only the core and the NVRAM key need a reboot. Library and flag changes affect new processes, so after each one run
`killall VTDecoderXPCService` (as your user) and relaunch the test app. The safety margin comes from one change per
test step, not from a reboot per step. If anything hangs, a reboot after `--restore` is the way out.

```
# R1 - the reboot you have pending anyway: core-idrfix (on disk) becomes active. Check:
bash ~/hackintosh/usb/video-integrated-20261215/install-video-integrated.sh status     # running core 1E77768F (core-idrfix)
bash ~/hackintosh/usb/arc-xegfx/video/core-idrfix/repro/run-repro.sh                   # optional; per its README
cd ~/hackintosh/usb/video-integrated-20261215
bash test/run-plan.sh 0                                   # baseline vtcheck2 with 374d286a
bash test/run-plan.sh 1                                   # (1) encode in-process, nothing installed
sudo bash install-video-integrated.sh files               # (2) files, all flags off
bash test/run-plan.sh 2                                   #     vtcheck2 must equal the baseline; no venc/xejpeg log
sudo bash install-video-integrated.sh flag venc on        # (3)
bash test/run-plan.sh 3
bash test/run-plan.sh 4-pre                               # (4) MFX JPEG raw + VT harness first
sudo bash install-video-integrated.sh flag jpeg on
bash test/run-plan.sh 4
bash test/run-plan.sh 5-pre                               # (5) first ever MFX MPEG-2 submissions; stop on any hang/reset
sudo bash install-video-integrated.sh flag mpeg2 on
bash test/run-plan.sh 5
bash test/run-plan.sh 6-pre                               # (6) AV1 encode test; ONLY if it passes:
sudo bash install-video-integrated.sh flag venc-av1 on
bash test/run-plan.sh 6
sudo bash install-video-integrated.sh core                # (7) new core (Aux KC via install-video-system.sh core)
sudo bash install-video-integrated.sh nvram-jpeg on
# R2 - reboot
bash test/run-plan.sh 7                                   # nub has AppleJPEGNumCores, JPEG HW-required OK out-of-process
```

If step 4 or 5 fails, leave that flag off and continue with the next step. Step 7 needs `flag jpeg on`.
`run-plan.sh` writes its outputs to `~/video-integrated-tests/`.

## Verification

- `bash install-video-integrated.sh status` shows the core UUID, the installed shas (each labelled), the flags, both
  NVRAM keys and the nub.
- Logs:
  - `/usr/bin/log show --last 10m --predicate 'subsystem == "com.hp.xegfx" AND category == "vtoop"'` (decode takeover)
  - `... 'subsystem == "io.github.yusufklncc.intelxe.venc"'` (encoder registration and probe)
  - `... 'subsystem == "io.hackintosh.xejpeg"'` (JPEG/MPEG-2 registration and takeover)
- Kernel: `/usr/bin/log show --last 10m --predicate 'sender == "XeGfx"'`. There must be no hang, reset, wedged or
  fault messages.
- Offline, any time (no GPU): `sh test/build-tests.sh && build/gatetest && build/loadtest lib/libintelxeav1dec.dylib`.

## Rollback (never `install-video-system.sh --off`)

| what | how |
|---|---|
| One feature | `sudo bash install-video-integrated.sh flag <name> off`, then `killall VTDecoderXPCService` and relaunch apps. |
| One process | `INTELXE_NO_VENC=1`, `XEJPEG_OFF=1`, `XEMPEG2_OFF=1`, `XE_VTOOP_OFF=1`. |
| All userland | `sudo bash install-video-integrated.sh --restore`. All flags go, the 3 new files are removed, libintelxeav1dec goes back to exactly 374d286a, and `xegfx-vt-jpeg` is deleted. Then `killall VTDecoderXPCService`. Backups of what was replaced are in `/var/db/hp-xegfx-integrated/`. |
| JPEG key only | `sudo bash install-video-integrated.sh nvram-jpeg off`, then reboot. |
| Core | `sudo bash install-video-integrated.sh core-restore` puts core-idrfix 6cbf4b1a back through `install-video-system.sh core` and deletes the NVRAM key. Then reboot. |
| Decoder hang (as in the FIX note) | `sudo bash ~/hackintosh/usb/arc-xegfx/install-video-system.sh flag off` and `killall VTDecoderXPCService`. |

## Rebuild

- `sh build-merged-lib.sh [outdir] [merged|base]`: the merged library (80f0ca25) and vtoopcheck. `base` builds the
  unmodified 374d286a sources (b2f649c3) for comparison. Headers come from `~/hackintosh/src/video-encode/ffbuild`.
- `bash build-core.sh`: runs the 6cbf4b1a gate, builds the patched core twice and the marker checks, then writes
  `core/XeGfx.kext`.
- `sh test/build-tests.sh`: gatetest, loadtest and vtcheck2-default.

Sources:

- `src/igmd-videotoolbox/` and `src/xe_vtoop_hook.c.374d286a` are video-system 374d286a.
- `src/xe_vtoop_hook.c` and `src/venc_autoreg.c` are the merged sources.
- `patches/` holds the three diffs.
