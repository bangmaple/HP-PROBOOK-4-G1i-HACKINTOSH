// calround: does WindowServer (CoreAnimation render server, on XeMTL) apply cornerRadius/masksToBounds to layers whose
// contents are an IOSurface (what Chrome's delegated compositing hands over) and to plain colour layers?
// Shows a window with 4 layers for 1.5 s, captures it with screencapture -l, prints corner/centre pixels.
// build: clang -fobjc-arc -O1 -o calround calround.m -framework AppKit -framework QuartzCore -framework IOSurface
#import <AppKit/AppKit.h>
#import <QuartzCore/QuartzCore.h>
#import <IOSurface/IOSurface.h>
static IOSurfaceRef blue_surface(int w, int h) {
    IOSurfaceRef s = IOSurfaceCreate((__bridge CFDictionaryRef)@{ (id)kIOSurfaceWidth: @(w), (id)kIOSurfaceHeight: @(h),
        (id)kIOSurfaceBytesPerElement: @4, (id)kIOSurfacePixelFormat: @((uint32_t)'BGRA') });
    IOSurfaceLock(s, 0, NULL); uint32_t *p = IOSurfaceGetBaseAddress(s); size_t row = IOSurfaceGetBytesPerRow(s) / 4;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) p[y * row + x] = 0xff0000ffu;   // BGRA little endian: blue
    IOSurfaceUnlock(s, 0, NULL); return s;
}
int main(int argc, char **argv) { @autoreleasepool {
    [NSApplication sharedApplication]; [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(200, 200, 440, 120) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    w.title = @"calround"; NSView *v = w.contentView; v.wantsLayer = YES; v.layer.backgroundColor = NSColor.whiteColor.CGColor;
    for (int i = 0; i < 4; i++) {
        CALayer *l = [CALayer layer]; l.frame = CGRectMake(10 + i * 108, 10, 100, 100); l.cornerRadius = 50; l.masksToBounds = YES;
        if (i == 0) l.backgroundColor = NSColor.blueColor.CGColor;                       // colour layer
        else if (i == 1) l.contents = (__bridge id)blue_surface(200, 200);                // IOSurface contents (Chrome style)
        else if (i == 2) { CALayer *c = [CALayer layer]; c.frame = l.bounds; c.contents = (__bridge id)blue_surface(200, 200); [l addSublayer:c]; } // clipped sublayer
        else { l.contents = (__bridge id)blue_surface(200, 200); l.cornerCurve = kCACornerCurveContinuous; }
        [v.layer addSublayer:l];
    }
    [w makeKeyAndOrderFront:nil]; [NSApp activateIgnoringOtherApps:YES];
    const char *out = argc > 1 ? argv[1] : "/tmp/calround.png";
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        char cmd[512]; snprintf(cmd, sizeof cmd, "/usr/sbin/screencapture -o -x -l%ld '%s'", (long)w.windowNumber, out); int r = system(cmd);
        printf("screencapture rc %d -> %s\n", r, out); [NSApp terminate:nil]; });
    [NSApp run]; return 0; } }
