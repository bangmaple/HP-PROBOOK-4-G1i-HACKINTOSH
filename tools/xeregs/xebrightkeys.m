// xebrightkeys - LaunchAgent: brightness keys -> xebright (HP ProBook 4 G1i, Arc 140T, XeGfx).
// Catches system media-key events NX_KEYTYPE_BRIGHTNESS_UP/DOWN (NSSystemDefined subtype 8) and
// F14/F15 (Apple brightness keys on external keyboards), stepping the panel PWM by 6 %.
// Needs Accessibility permission for /usr/local/bin/xebrightkeys.
#import <AppKit/AppKit.h>
#include <stdlib.h>
#include <IOKit/hidsystem/ev_keymap.h>   /* NX_KEYTYPE_BRIGHTNESS_UP/DOWN */

#define XEBRIGHT "/usr/local/bin/xebright"
static CFMachPortRef tap;

static void step(int up) {
    system(up ? XEBRIGHT " +6 >/dev/null && " XEBRIGHT " --save" : XEBRIGHT " -6 >/dev/null && " XEBRIGHT " --save");
}

static CGEventRef cb(CGEventTapProxy p, CGEventType t, CGEventRef e, void *u) {
    if (t == kCGEventTapDisabledByTimeout || t == kCGEventTapDisabledByUserInput) { CGEventTapEnable(tap, true); return e; }
    if (t == kCGEventKeyDown) {
        int64_t kc = CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode);
        if (kc == 107) { step(0); return NULL; }   // F14
        if (kc == 113) { step(1); return NULL; }   // F15
        return e;
    }
    if ((int)t == (int)NSEventTypeSystemDefined) {
        NSEvent *ev = [NSEvent eventWithCGEvent:e];
        if (ev.subtype == 8) {
            int key = (int)((ev.data1 & 0xFFFF0000) >> 16), down = ((ev.data1 & 0xFF00) >> 8) == 0xA;
            if (key == NX_KEYTYPE_BRIGHTNESS_UP || key == NX_KEYTYPE_BRIGHTNESS_DOWN) {
                if (down) step(key == NX_KEYTYPE_BRIGHTNESS_UP);
                return NULL;
            }
        }
    }
    return e;
}

int main(void) {
    @autoreleasepool {
        CGEventMask m = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(NSEventTypeSystemDefined);
        tap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, m, cb, NULL);
        if (!tap) { fprintf(stderr, "event tap failed - grant Accessibility to /usr/local/bin/xebrightkeys\n"); return 1; }
        CFRunLoopAddSource(CFRunLoopGetCurrent(), CFMachPortCreateRunLoopSource(NULL, tap, 0), kCFRunLoopCommonModes);
        CGEventTapEnable(tap, true);
        system(XEBRIGHT " --restore >/dev/null 2>&1");
        CFRunLoopRun();
    }
    return 0;
}
