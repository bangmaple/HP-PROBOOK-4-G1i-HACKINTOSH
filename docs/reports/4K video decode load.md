# 4K YouTube lag: is VP9/AV1 decoded on the GPU? (2026-12-16, boot 03:46)

Nothing was installed or changed. No build was staged because the decoder is not the cause (see below).

## Short answer
- **VP9 and AV1 in Chrome already decode in hardware**, on our IntelXe Vulkan Video decoder (`/Library/GPUBundles/xemtl/libintelxeav1dec.dylib`, sha256 0c801aa5, from usb/video-prores-mp4v-20261215). It runs inside Chrome's GPU process. Apple's software VP9/AV1 decoders are not used, and neither is VTDecoderXPCService.
- **The 116 % VTDecoderXPCService in the live sample came from System Settings > Displays, not from YouTube.** `DisplaysExt` decodes the 4K HEVC 10-bit Aerial wallpaper preview with Apple's software decoder `VCPHEVC.bundle`, inside VTDecoderXPCService pid 1379. That one session used 56.9 s of CPU between 03:48:34 and 03:54:24. It was the only busy VT service this boot. The same DisplaysExt-to-VCPHEVC pattern shows in earlier boots (03:02, 03:10, 03:45). It fit the timing because the user had Displays open for the Rotation test.
- **PL4 is not set low.** It is 127 W in both MSR 0x601 and MMIO 0x59B0, while the package draws only about 28 W. The GT "PL4" flag (0x1381A8 bit 8) is PCODE's peak-current (EDP/IccMax) reason. The CPU side shows the same thing (0x64F "other_edp"). It does cap GT clocks (act 1250–1700 MHz against a request of about 2000), but it comes from current and thermal headroom, not a power value we can raise safely.
- **What is actually saturated:** GT0 render is 76–90 % busy at 1250 MHz, and WindowServer uses 86–100 % CPU all the time, even when no test video is playing. WindowServer has used 12:53 of CPU in about 17 minutes of uptime. The lag comes from the 3-display compositing/present path, made worse by the GPU's EDP/thermal clock cap, not from video decode.

## Evidence
1. Controlled test. I started a separate Chrome 159 instance with a temporary profile and remote debugging, muted, playing YouTube "LXb3EKWsInQ" (4K60). I read the CDP Media domain:
   - `Selected VideoToolboxVideoDecoder ... codec: vp9, profile0, coded size [3840,2160]` and `kIsPlatformVideoDecoder = true`. Earlier steps went through AV1 1080p and VP9 1440p, also via VideoToolboxVideoDecoder.
   - Stats for nerds: `vp09.00.51.08 ... 3840x2160@60`. Frames 783 → 2756 in 33 s, which is 60 fps. Dropped frames 338 → 400 (about 1.3/s, roughly 2 %, after the startup ramp).
   - The test Chrome GPU process used 26–50 % CPU. It had libintelxeav1dec, libvulkan_intel and libavcodec mapped, plus a **second IOAccelXeGfxDRMClient**, which is the Vulkan Video device. No Apple VP9/AV1 bundle was mapped (AV1DecoderSW not loaded). VTDecoderXPCService stayed at 0 %. Software VP9 at 4K60 would need several cores.
   - Chrome's GPU process writes almost nothing to os_log, so our "session in ..." lines never show up for Chrome. Don't read the missing logs as "not used".
2. VTDecoderXPCService this boot: pid 776 served WallpaperAerials through IntelXe and used 0.24 s of CPU. Pid 1379 served `DisplaysExt` (client pid 1374): the vtoop log shows `IntelXe decoder for hvc1 created`, then the connection is cancelled at once, then `(VCPHEVC) unrecognised property key`, then a software decode for about 6 minutes. Our decoder never logged "session in" for that client, so StartSession never ran on our side. VT dropped our instance and used VCPHEVC.
3. Power/thermal (`debug.hphwp.status`, `debug.xegfxaccel_gpu_sensors_status`): PL1/PL2 1024 W (HWPFix), PSys PL1/PL2 139/140 W, VR_CUR/PL4 127 W, LIMIT_REASONS 0x11001100 (other EDP + max turbo), GT 0x1381A8 = 0x01000100 (bit 8 now and logged), package 86–92 °C (tjmax 105). On AC, DC_PL4 is not applied.

## Option review
- (a) Building VP9/AV1 hardware decode is **not needed**. It already exists (vtdirect_vp9.c / vtdirect_av1.c, direct Vulkan path) and works.
- (b) Reporting VP9/AV1 as not hardware-supported would be **harmful**. Chrome would switch to libvpx/dav1d software decode, and YouTube's H.264 tops out at 1080p.
- (c) Safari: VTDecoderXPCService's avd.vp9/avd.av1 items are rerouted to IntelXe (`vtoop: 4/4 AVD registry items now served by IntelXe`), so Safari VP9 should also be hardware. Safari 4K was not tested in this run.

## Recommended fix / next steps
1. Close System Settings (Displays) while watching video. That removes the software HEVC load (about 1–1.2 cores). Follow-up for the video agent: find out why DisplaysExt drops the IntelXe HEVC instance before StartSession (likely a property or pixel-format query). Log `CopySupportedPropertyDictionary`/`SetProperties` failures in libintelxeav1dec, then make our decoder accept that client so it uses the GPU instead of VCPHEVC.
2. Main lag cause → **display agent**: WindowServer at 86–100 % CPU and GT0 at about 80 % busy with 3 heads (X5 zero-copy, accel 0.1.16/0.1.17). That is where the GPU time goes, not decode.
3. Don't raise PL4 or IccMax. PL4 is already 127 W. The EDP/IccMax limit would need OC-mailbox overrides, which are risky on HP firmware. Lowering CPU load (items 1–2) and temperature gives the GT back its headroom.
4. Optional, small gain: ANV has no transfer-only queue on this device, so the per-frame 4K copy into the IOSurface runs on the graphics queue (`copy engine family 0`). The kernel does have bcs0. Exposing a blitter queue in ANV would take about 12 MB/frame of copy work off render (estimated 5 % of RCS at 4K60). It needs a Mesa change, and the Mesa source is not local.
5. Quick user-side workaround: cap YouTube at 1440p on the LG, or use 4K30 content.
