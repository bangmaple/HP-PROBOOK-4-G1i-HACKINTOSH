// vtcheck2-default (video-integrated-20261215): vtcheck2 with the "any" sessions created with NO specification
// (VideoToolbox default: hardware allowed) instead of Enable...HardwareAccelerated...=kCFBooleanFalse, which per the SDK
// header means "hardware decode will never be used" - the reason vtcheck2 "decode (any)" always reports HW=no.
// vtcheck2: VideoToolbox HW decode/encode report.
// 1) VTIsHardwareDecodeSupported per codec  2) VTCopyVideoEncoderList (HW flag)
// 3) live test: encode 8 frames 1280x720 (any encoder), then decode them with
//    RequireHardwareAcceleratedVideoDecoder -> proves a HW decoder actually runs.
#include <VideoToolbox/VideoToolbox.h>
#include <CoreVideo/CoreVideo.h>
#include <stdio.h>
#include <string.h>
#include <dlfcn.h>

static char *fcc(uint32_t t, char *b) { b[0]=t>>24; b[1]=t>>16; b[2]=t>>8; b[3]=t; b[4]=0; return b; }
static CFMutableArrayRef g_samples;
static int g_decoded, g_decerr;

static void enc_cb(void *r, void *s, OSStatus st, VTEncodeInfoFlags f, CMSampleBufferRef sb) {
    if (st == noErr && sb) CFArrayAppendValue(g_samples, sb);
}
static void dec_cb(void *r, void *s, OSStatus st, VTDecodeInfoFlags f, CVImageBufferRef ib, CMTime pts, CMTime d) {
    if (st == noErr && ib) g_decoded++; else g_decerr = (int)st;
}
static CFDictionaryRef spec(const void *k, int on) {
    const void *v = on ? kCFBooleanTrue : kCFBooleanFalse;
    return CFDictionaryCreate(NULL, &k, &v, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
}

static void live(CMVideoCodecType t, const char *name, int hwenc) {
    char b[8];
    g_samples = CFArrayCreateMutable(NULL, 0, &kCFTypeArrayCallBacks); g_decoded = 0; g_decerr = 0;
    VTCompressionSessionRef cs = NULL;
    CFDictionaryRef es = hwenc ? spec(kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder, 1) : NULL;
    OSStatus st = VTCompressionSessionCreate(NULL, 1280, 720, t, es, NULL, NULL, enc_cb, NULL, &cs);
    if (es) CFRelease(es);
    if (st) { printf("  %-5s %s encode session: FAIL %d\n", name, hwenc ? "HW-required" : "default", (int)st); return; }
    CFBooleanRef usinghw = NULL;
    VTSessionCopyProperty(cs, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder, NULL, &usinghw);
    CVPixelBufferPoolRef pool = VTCompressionSessionGetPixelBufferPool(cs);
    for (int i = 0; i < 8 && pool; i++) {
        CVPixelBufferRef pb = NULL; CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &pb);
        if (!pb) break;
        CVPixelBufferLockBaseAddress(pb, 0);
        for (size_t p = 0; p < CVPixelBufferGetPlaneCount(pb); p++)
            memset(CVPixelBufferGetBaseAddressOfPlane(pb, p), 16 + i * 20, CVPixelBufferGetBytesPerRowOfPlane(pb, p) * CVPixelBufferGetHeightOfPlane(pb, p));
        CVPixelBufferUnlockBaseAddress(pb, 0);
        VTCompressionSessionEncodeFrame(cs, pb, CMTimeMake(i, 30), CMTimeMake(1, 30), NULL, NULL, NULL);
        CVPixelBufferRelease(pb);
    }
    VTCompressionSessionCompleteFrames(cs, kCMTimeInvalid);
    printf("  %-5s encode (%s): %ld samples, encoder HW=%s\n", name, hwenc ? "HW-required" : "default",
           (long)CFArrayGetCount(g_samples), usinghw == kCFBooleanTrue ? "YES" : "no");
    if (usinghw) CFRelease(usinghw);
    VTCompressionSessionInvalidate(cs); CFRelease(cs);
    if (CFArrayGetCount(g_samples) == 0) return;
    CMFormatDescriptionRef fd = CMSampleBufferGetFormatDescription((CMSampleBufferRef)CFArrayGetValueAtIndex(g_samples, 0));
    for (int hw = 1; hw >= 0; hw--) {
        VTDecompressionSessionRef ds = NULL; g_decoded = 0; g_decerr = 0;
        CFDictionaryRef dsp = hw ? spec(kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder, 1) : NULL;
        VTDecompressionOutputCallbackRecord cb = { dec_cb, NULL };
        st = VTDecompressionSessionCreate(NULL, fd, dsp, NULL, &cb, &ds);
        if (dsp) CFRelease(dsp);
        if (st) { printf("  %-5s decode (%s): session FAIL %d\n", name, hw ? "HW-required" : "default", (int)st); continue; }
        CFBooleanRef u = NULL;
        VTSessionCopyProperty(ds, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder, NULL, &u);
        for (CFIndex i = 0; i < CFArrayGetCount(g_samples); i++)
            VTDecompressionSessionDecodeFrame(ds, (CMSampleBufferRef)CFArrayGetValueAtIndex(g_samples, i), 0, NULL, NULL);
        VTDecompressionSessionWaitForAsynchronousFrames(ds);
        printf("  %-5s decode (%s): %d/%ld frames, decoder HW=%s%s\n", name, hw ? "HW-required" : "default", g_decoded,
               (long)CFArrayGetCount(g_samples), u == kCFBooleanTrue ? "YES" : "no", g_decerr ? " (error seen)" : "");
        if (u) CFRelease(u);
        VTDecompressionSessionInvalidate(ds); CFRelease(ds);
    }
    (void)b;
}

int main(int argc, char **argv) {
    char b[8];
    // -metal: create the Metal device first (XeMTLDriver registers the IntelXe VT decoders at device init)
    if (argc > 1 && !strcmp(argv[1], "-metal")) {
        void *m = dlopen("/System/Library/Frameworks/Metal.framework/Metal", RTLD_NOW);
        void *(*mk)(void) = m ? (void *(*)(void))dlsym(m, "MTLCreateSystemDefaultDevice") : NULL;
        printf("== Metal device: %s\n", mk && mk() ? "created" : "NONE");
    }
    struct { const char *n; CMVideoCodecType t; } c[] = {
        {"H.264", kCMVideoCodecType_H264}, {"HEVC", kCMVideoCodecType_HEVC}, {"HEVC+alpha", kCMVideoCodecType_HEVCWithAlpha},
        {"VP9", kCMVideoCodecType_VP9}, {"AV1", kCMVideoCodecType_AV1}, {"JPEG", kCMVideoCodecType_JPEG},
        {"ProRes422", kCMVideoCodecType_AppleProRes422}, {"MPEG-2", kCMVideoCodecType_MPEG2Video}, {"MPEG-4", kCMVideoCodecType_MPEG4Video},
    };
    printf("== VTIsHardwareDecodeSupported\n");
    for (unsigned i = 0; i < sizeof c / sizeof *c; i++)
        printf("  %-10s %s\n", c[i].n, VTIsHardwareDecodeSupported(c[i].t) ? "YES" : "no");
    printf("== VTCopyVideoEncoderList\n");
    CFArrayRef list = NULL;
    if (VTCopyVideoEncoderList(NULL, &list) == noErr && list) {
        for (CFIndex i = 0; i < CFArrayGetCount(list); i++) {
            CFDictionaryRef d = CFArrayGetValueAtIndex(list, i);
            CFNumberRef ct = CFDictionaryGetValue(d, kVTVideoEncoderList_CodecType);
            CFStringRef id = CFDictionaryGetValue(d, kVTVideoEncoderList_EncoderID);
            CFBooleanRef hw = CFDictionaryGetValue(d, kVTVideoEncoderList_IsHardwareAccelerated);
            uint32_t t = 0; if (ct) CFNumberGetValue(ct, kCFNumberSInt32Type, &t);
            char ids[256] = ""; if (id) CFStringGetCString(id, ids, sizeof ids, kCFStringEncodingUTF8);
            printf("  %s  HW=%-3s  %s\n", fcc(t, b), hw == kCFBooleanTrue ? "YES" : "no", ids);
        }
        CFRelease(list);
    }
    printf("== live encode -> decode (1280x720, 8 frames)\n");
    live(kCMVideoCodecType_H264, "H.264", 1);
    live(kCMVideoCodecType_H264, "H.264", 0);
    live(kCMVideoCodecType_HEVC, "HEVC", 1);
    live(kCMVideoCodecType_HEVC, "HEVC", 0);
    live(kCMVideoCodecType_JPEG, "JPEG", 0);
    return 0;
}
