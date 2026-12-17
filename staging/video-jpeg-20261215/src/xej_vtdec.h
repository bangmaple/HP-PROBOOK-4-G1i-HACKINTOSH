// SPDX-License-Identifier: MIT
// xej_vtdec.h: what the VideoToolbox decoders of libxejpegdec.dylib share (xej_vtdec.c, xem2_vtdec.c, xe_media_attach.c)
#ifndef XEJ_VTDEC_H
#define XEJ_VTDEC_H
#include <CoreFoundation/CoreFoundation.h>
#include "video-system-src-copy/igmd-videotoolbox/vtplugin.h"
#include "xej_drm.h"

#define XEJ_FLAG_FILE   "/Library/GPUBundles/xemtl/enable-vt-jpeg"    // JPEG/MJPEG decoders (in-process + out-of-process)
#define XEM2_FLAG_FILE  "/Library/GPUBundles/xemtl/enable-vt-mpeg2"   // MPEG-2 decoder (in-process + out-of-process)

typedef OSStatus (*VTVideoDecoderInstanceCreateFn)(FourCharCode, CFAllocatorRef, VTVideoDecoderRef *);

int xejv_flag_ok(const char *path);                 // exists, root-owned, not group/other-writable
int xejv_register(const FourCharCode *codecs, int n, CFStringRef impl_id, VTVideoDecoderInstanceCreateFn fn);
int xejv_device_usable(void);                       // opens + self-tests the device once per process
int xejv_device_acquire(XejDev **d);                // 0: device locked for one submission; -1 unusable
void xejv_device_release(int failed);

OSStatus XeJpegDec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out);
OSStatus XeMpeg2Dec_CreateInstance(FourCharCode c, CFAllocatorRef a, VTVideoDecoderRef *out);
int XeJpeg_Register(int force);
int XeMpeg2_Register(int force);
#endif
