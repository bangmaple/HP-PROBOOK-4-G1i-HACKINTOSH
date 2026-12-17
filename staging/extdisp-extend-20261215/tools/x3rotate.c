/*
 * x3rotate: rotate the X3 external display without the System Settings menu.
 *   x3rotate 0|90|180|270
 * Sends IOFramebuffer's own rotation request (IOServiceRequestProbe with kIOFBSetTransform | transform << 16, the call
 * displayplacer and System Settings' rotation end up in) to the XeGfxExtFramebuffer.  IOFramebuffer::selectTransform
 * then raises a connect change; IOGraphicsLib rebuilds the mode list with the transform (rotated detailed timings,
 * kIOScaleRotateFlags) and WindowServer picks the rotated desktop.  Transform values: 90 = 0x30, 180 = 0x60, 270 = 0x50.
 */
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv)
{
    if (argc != 2) { fprintf(stderr, "usage: %s 0|90|180|270\n", argv[0]); return 2; }
    unsigned deg = (unsigned)atoi(argv[1]), t;
    switch (deg) { case 0: t = 0; break; case 90: t = 0x30; break; case 180: t = 0x60; break; case 270: t = 0x50; break;
                   default: fprintf(stderr, "angle must be 0, 90, 180 or 270\n"); return 2; }
    io_service_t fb = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("XeGfxExtFramebuffer"));
    if (!fb) { fprintf(stderr, "no XeGfxExtFramebuffer (extended display not active)\n"); return 1; }
    kern_return_t kr = IOServiceRequestProbe(fb, 0x00000400u | (t << 16));
    IOObjectRelease(fb);
    printf("rotate %u -> transform 0x%x: %s (0x%x)\n", deg, t, kr == KERN_SUCCESS ? "requested" : "FAILED", kr);
    return kr == KERN_SUCCESS ? 0 : 1;
}
