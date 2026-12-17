// SPDX-License-Identifier: MIT
// xec.h: libxevtcompute.dylib - VideoToolbox decoders for codecs the Arc 140T media engine does NOT have:
//   ProRes 422/4444 (apco/apcs/apcn/apch/ap4h/ap4x): FFmpeg's ProRes decoder with its Vulkan compute hwaccel
//     (bitstream VLD + IDCT run as compute shaders on the render GT through Mesa ANV), CPU repack into the IOSurface;
//     FFmpeg's CPU decoder (slice threads) when the Vulkan device or a frame fails.
//   MPEG-4 Part 2 (mp4v, Simple/Advanced Simple incl. DivX/Xvid): FFmpeg's mpeg4 decoder on the CPU, decoding straight
//     into IOSurface-backed pixel buffers (no copy) - there is no GPU path for it.
// Neither is fixed-function hardware decode. "Hardware" in VideoToolbox's sense (VTIsHardwareAccelerated) is a label.
#ifndef XEC_H
#define XEC_H
#include "vtplugin.h"
#include <os/log.h>

#define XEC_DIR          "/Library/GPUBundles/xemtl"
#define XEC_FLAG_PRORES  XEC_DIR "/enable-vt-prores"          // ProRes decoder (in-process + out-of-process)
#define XEC_FLAG_PRSW    XEC_DIR "/enable-vt-prores-swslots"  // also Apple's software ProRes item in VTDecoderXPCService
#define XEC_FLAG_MP4V    XEC_DIR "/enable-vt-mp4v"            // MPEG-4 Part 2 decoder (in-process + out-of-process)
#define XEC_FLAG_PRCPU   XEC_DIR "/enable-vt-prores-cpu"      // ProRes on libavcodec's CPU decoder instead of Vulkan compute

#define XEC_APPLE_PRORES "com.apple.videotoolbox.videodecoder.prores"
#define XEC_APPLE_MP4V   "com.apple.videotoolbox.videodecoder.mp4v"

typedef OSStatus (*XecFactory)(FourCharCode, CFAllocatorRef, VTVideoDecoderRef *);

os_log_t xec_log(void);
int xec_flag_ok(const char *path);                 // lstat: regular file, root-owned, not group/other-writable
int xec_register(const FourCharCode *codecs, int n, CFStringRef impl_id, XecFactory fn);
XecFactory xec_apple_factory(const char *impl_id); // Apple's factory for an item (the original if we took it over)
void xec_av_log_init(void);

// Apple's decoder object behind one of ours (hand-over): the session is Apple's from then on
typedef struct { VTVideoDecoderRef d; } XecApple;
int xec_apple_start(XecApple *a, const char *impl_id, FourCharCode c, VTVideoDecoderSession s, CMVideoFormatDescriptionRef fd);
const VTVideoDecoderClass *xec_apple_cls(const XecApple *a);
const CMBaseClass *xec_apple_base(const XecApple *a);

// the process's Vulkan device (compute) for libavcodec; NULL if unusable. xec_vk_put after av_buffer_unref.
struct AVBufferRef;
struct AVBufferRef *xec_vk_get(void);
void xec_vk_put(void);
void xec_vk_failed(void);                          // a GPU frame failed: after 4 the process stops using the GPU

OSStatus XeProResDec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out);
OSStatus XeMp4vDec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out);
int XeProRes_Register(int force);
int XeMp4v_Register(int force);

// statistics (tests): frames by path
typedef struct { uint64_t pr_gpu, pr_cpu, pr_apple, mp4_frames, mp4_zero_copy, mp4_apple; int gpu_fails; } XecStats;
extern XecStats g_xec_stats;
#endif
