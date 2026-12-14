// Report VideoToolbox hardware decode support per codec.
#include <VideoToolbox/VideoToolbox.h>
#include <stdio.h>
int main(void) {
    struct { const char *n; CMVideoCodecType t; } c[] = {
        {"H.264", kCMVideoCodecType_H264}, {"HEVC", kCMVideoCodecType_HEVC},
        {"VP9", kCMVideoCodecType_VP9}, {"AV1", kCMVideoCodecType_AV1},
        {"ProRes 422", kCMVideoCodecType_AppleProRes422}, {"MPEG-2", kCMVideoCodecType_MPEG2Video},
    };
    for (unsigned i = 0; i < sizeof c / sizeof *c; i++)
        printf("%-10s hardware decode: %s\n", c[i].n, VTIsHardwareDecodeSupported(c[i].t) ? "YES" : "no");
    return 0;
}
