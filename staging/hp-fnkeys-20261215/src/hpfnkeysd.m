// hpfnkeysd 1.1 - HP ProBook 4 G1i Fn keys for macOS: MIC MUTE (default) and, opt-in, AIRPLANE MODE.
// v1.1: airplane handling is OFF unless --airplane is given (the ProBook 4 G1i 14 has no airplane key);
//       --keywatch prints every key code the system sees (capture / probe aid).
//
// Airplane key: the HP firmware handles it in SMM and raises software GPE 0x62; _L62 sees E523 == 5
// and calls \_SB.HIDD.HPEM(8) -> Notify(HIDD, 0xC0) (Intel HID event filter INTC10CB, event 8 =
// KEY_RFKILL in Linux intel-hid). macOS has no driver for HIDD, but every ACPI Notify is delivered
// to IOKit general-interest listeners on the IOACPIPlatformDevice nub (message 0xe0028010,
// argument = notify value). This agent listens on HIDD; no ACPI patch and no permission needed.
//
// Mic mute key: PS/2 scan code e0 01 (Linux hwdb: HP ProBook KEYBOARD_KEY_81=micmute). VoodooPS2
// maps it to nothing (DEADKEY). SSDT-HPFNKEYS (RMCF "Custom ADB Map" e001=5a) turns it into F20;
// this agent catches F20 with an event tap (Accessibility; falls back to listen-only).
// F19 is also accepted as "airplane" in case a PS/2 airplane scan code is mapped to it later.
//
//   hpfnkeysd                 run (LaunchAgent): F20 -> mic mute toggle
//   hpfnkeysd --airplane      also handle Notify(HIDD,0xC0) and F19 as airplane (Wi-Fi + Bluetooth)
//   hpfnkeysd --keywatch      print every keyDown/keyUp/system-defined key event (Input Monitoring)
//   hpfnkeysd --status        print mic / Wi-Fi / HIDD state (add --nobt to skip Bluetooth)
//   hpfnkeysd --mic-toggle    toggle the microphone once
//   hpfnkeysd --airplane-toggle
//   hpfnkeysd --watch         print ACPI notifies on HIDD/WMIV/PS2K and F19/F20 presses (diagnostic)
//   options: --nobt (airplane = Wi-Fi only)  --nonotify (no Notification Center banners)
//   internal: --bt-get, --bt-set 0|1 (run in a child process so a TCC abort cannot kill the agent)
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <CoreWLAN/CoreWLAN.h>
#include <CoreAudio/CoreAudio.h>
#include <IOKit/IOKitLib.h>
#include <IOKit/IOMessage.h>
#include <spawn.h>
#include <sys/wait.h>
#include <signal.h>
#include <mach-o/dyld.h>

extern char **environ;
extern int IOBluetoothPreferenceGetControllerPowerState(void);
extern void IOBluetoothPreferenceSetControllerPowerState(int state);

#define ACPI_NOTIFY_MSG 0xe0028010u   /* kIOACPIMessageDeviceNotification (observed on 25G342) */
#define KC_F19 80
#define KC_F20 90

static BOOL gUseBT = YES, gNotify = YES, gWatch = NO, gAirplane = NO, gKeyWatch = NO;
static char gSelf[PATH_MAX];
static CFMachPortRef gTap;
static dispatch_queue_t gQ;
static IONotificationPortRef gPort;

static void say(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void say(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *s = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    NSDateFormatter *df = [NSDateFormatter new]; df.dateFormat = @"yyyy-MM-dd HH:mm:ss.SSS";
    fprintf(stdout, "%s hpfnkeysd: %s\n", [[df stringFromDate:[NSDate date]] UTF8String], s.UTF8String);
    fflush(stdout);
}

static NSString *stateDir(void) {
    NSString *d = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/hpfnkeys"];
    [[NSFileManager defaultManager] createDirectoryAtPath:d withIntermediateDirectories:YES attributes:nil error:nil];
    return d;
}

// run argv[0..] and wait at most `secs`; returns exit status (or -1/-signal)
static int run(const char *const argv[], int secs, char *out, size_t outlen) {
    int pfd[2] = {-1, -1};
    posix_spawn_file_actions_t fa; posix_spawn_file_actions_init(&fa);
    if (out && pipe(pfd) == 0) {
        posix_spawn_file_actions_adddup2(&fa, pfd[1], 1);
        posix_spawn_file_actions_addclose(&fa, pfd[0]);
    }
    pid_t pid;
    int rc = posix_spawn(&pid, argv[0], &fa, NULL, (char *const *)argv, environ);
    posix_spawn_file_actions_destroy(&fa);
    if (pfd[1] >= 0) close(pfd[1]);
    if (rc != 0) { if (pfd[0] >= 0) close(pfd[0]); return -1000; }
    size_t n = 0;
    if (out && pfd[0] >= 0) {
        ssize_t r;
        while (n + 1 < outlen && (r = read(pfd[0], out + n, outlen - 1 - n)) > 0) n += (size_t)r;
        out[n] = 0; close(pfd[0]);
    }
    int st = 0;
    for (int i = 0; i < secs * 20; i++) {
        pid_t w = waitpid(pid, &st, WNOHANG);
        if (w == pid) return WIFEXITED(st) ? WEXITSTATUS(st) : -WTERMSIG(st);
        usleep(50000);
    }
    kill(pid, SIGKILL); waitpid(pid, &st, 0);
    return -999;
}

static void banner(NSString *msg) {
    if (!gNotify) return;
    NSString *script = [NSString stringWithFormat:@"display notification \"%@\" with title \"HP Fn key\"", msg];
    dispatch_async(dispatch_get_global_queue(0, 0), ^{
        const char *argv[] = {"/usr/bin/osascript", "-e", script.UTF8String, NULL};
        run(argv, 10, NULL, 0);
    });
}

#pragma mark - microphone (CoreAudio, default input device)

static AudioObjectID defaultInput(void) {
    AudioObjectPropertyAddress a = {kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    AudioObjectID dev = kAudioObjectUnknown; UInt32 sz = sizeof dev;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &sz, &dev) != noErr) return kAudioObjectUnknown;
    return dev;
}

static NSString *devName(AudioObjectID dev) {
    AudioObjectPropertyAddress a = {kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain};
    CFStringRef s = NULL; UInt32 sz = sizeof s;
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &s) != noErr || !s) return @"?";
    return CFBridgingRelease(s);
}

static BOOL settable(AudioObjectID dev, AudioObjectPropertyAddress *a) {
    Boolean w = false;
    return AudioObjectHasProperty(dev, a) && AudioObjectIsPropertySettable(dev, a, &w) == noErr && w;
}

// mute: 1/0, or -1 if the device has no settable input mute
static int micMuteGet(AudioObjectID dev) {
    AudioObjectPropertyAddress a = {kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain};
    if (!settable(dev, &a)) return -1;
    UInt32 v = 0, sz = sizeof v;
    return AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &v) == noErr ? (v != 0) : -1;
}
static BOOL micMuteSet(AudioObjectID dev, int on) {
    AudioObjectPropertyAddress a = {kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput, kAudioObjectPropertyElementMain};
    UInt32 v = on ? 1 : 0;
    return settable(dev, &a) && AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof v, &v) == noErr;
}
// volume: main element, else channels 1 and 2; returns -1 if not available
static Float32 micVolGet(AudioObjectID dev) {
    for (UInt32 el = 0; el <= 2; el++) {
        AudioObjectPropertyAddress a = {kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, el};
        if (!AudioObjectHasProperty(dev, &a)) continue;
        Float32 v = 0; UInt32 sz = sizeof v;
        if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &v) == noErr) return v;
    }
    return -1;
}
static BOOL micVolSet(AudioObjectID dev, Float32 v) {
    BOOL ok = NO;
    for (UInt32 el = 0; el <= 2; el++) {
        AudioObjectPropertyAddress a = {kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyScopeInput, el};
        if (settable(dev, &a) && AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof v, &v) == noErr) { ok = YES; if (el == 0) break; }
    }
    return ok;
}

static void micToggle(void) {
    AudioObjectID dev = defaultInput();
    if (dev == kAudioObjectUnknown) { say(@"mic: no default input device"); banner(@"No microphone"); return; }
    NSString *volFile = [stateDir() stringByAppendingPathComponent:@"mic-volume"];
    int m = micMuteGet(dev); Float32 v = micVolGet(dev);
    BOOL muted = (m == 1) || (m == -1 && v == 0);
    if (muted) {
        if (m == 1) micMuteSet(dev, 0);
        if (v == 0) {
            Float32 r = [[NSString stringWithContentsOfFile:volFile encoding:NSUTF8StringEncoding error:nil] floatValue];
            if (r <= 0.01f || r > 1) r = 0.75f;
            micVolSet(dev, r);
        }
        say(@"mic: UNMUTED '%@' (mute prop %d, vol %.2f -> %.2f)", devName(dev), m, v, micVolGet(dev));
        banner(@"Microphone on");
    } else {
        BOOL ok = NO;
        if (m == 0) ok = micMuteSet(dev, 1);
        if (!ok && v > 0) {
            [[NSString stringWithFormat:@"%.3f", v] writeToFile:volFile atomically:YES encoding:NSUTF8StringEncoding error:nil];
            ok = micVolSet(dev, 0);
        }
        say(@"mic: MUTED '%@' via %@ (ok=%d)", devName(dev), (m == 0 ? @"mute property" : @"input volume 0"), ok);
        banner(ok ? @"Microphone muted" : @"Microphone mute FAILED");
    }
}

#pragma mark - radios

static CWInterface *wifiIf(void) { return [[CWWiFiClient sharedWiFiClient] interface]; }
static int wifiGet(void) { CWInterface *i = wifiIf(); return i ? (i.powerOn ? 1 : 0) : -1; }
static BOOL wifiSet(int on) {
    CWInterface *i = wifiIf(); if (!i || !i.interfaceName) return NO;
    const char *argv[] = {"/usr/sbin/networksetup", "-setairportpower", i.interfaceName.UTF8String, on ? "on" : "off", NULL};
    int rc = run(argv, 20, NULL, 0);
    if (rc != 0) say(@"wifi: networksetup rc=%d", rc);
    return rc == 0;
}
// Bluetooth in a child process: IOBluetooth may abort the process if TCC denies access.
static int btGet(void) {
    if (!gUseBT) return -1;
    char out[64] = {0};
    const char *argv[] = {gSelf, "--bt-get", NULL};
    int rc = run(argv, 8, out, sizeof out);
    if (rc != 0) { say(@"bt: helper rc=%d (no Bluetooth access?)", rc); return -1; }
    return atoi(out);
}
static BOOL btSet(int on) {
    if (!gUseBT) return NO;
    const char *argv[] = {gSelf, "--bt-set", on ? "1" : "0", NULL};
    int rc = run(argv, 12, NULL, 0);
    if (rc != 0) say(@"bt: helper rc=%d", rc);
    return rc == 0;
}

static void airplaneToggle(void) {
    NSString *f = [stateDir() stringByAppendingPathComponent:@"airplane.plist"];
    int w = wifiGet(), b = btGet();
    if (w == 1 || b == 1) {
        [@{@"wifi": @(w == 1), @"bt": @(b == 1)} writeToFile:f atomically:YES];
        if (w == 1) wifiSet(0);
        if (b == 1) btSet(0);
        say(@"airplane: ON (wifi %d->%d, bt %d->%d)", w, wifiGet(), b, gUseBT ? btGet() : -1);
        banner(@"Airplane mode on");
    } else {
        NSDictionary *s = [NSDictionary dictionaryWithContentsOfFile:f];
        BOOL rw = s ? [s[@"wifi"] boolValue] : YES, rb = s ? [s[@"bt"] boolValue] : YES;
        if (!rw && !rb) rw = YES;                 // never leave every radio off on "airplane off"
        if (rw) wifiSet(1);
        if (rb && b == 0) btSet(1);
        say(@"airplane: OFF (wifi %d->%d, bt %d->%d)", w, wifiGet(), b, gUseBT ? btGet() : -1);
        banner(@"Airplane mode off");
    }
}

#pragma mark - events

static uint64_t nowMs(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000000ull; }

static void doAction(int which) {   // 1 = mic, 2 = airplane; debounced, off the run loop
    static uint64_t last[3];
    uint64_t t = nowMs();
    if (t - last[which] < 700) return;
    last[which] = t;
    dispatch_async(gQ, ^{ if (which == 1) micToggle(); else airplaneToggle(); });
}

static void acpiCb(void *ref, io_service_t svc, natural_t type, void *arg) {
    unsigned v = (unsigned)(uintptr_t)arg;
    if (gWatch) { say(@"ACPI %s msg=0x%08x arg=0x%x", (const char *)ref, type, v); return; }
    if (type != ACPI_NOTIFY_MSG) return;
    if ((v & 0xFF) == 0xC0) { say(@"HIDD Notify 0xC0 (HP airplane key)"); doAction(2); }
    else say(@"HIDD Notify 0x%x ignored", v);
}

static int watchAcpi(BOOL all) {
    io_iterator_t it; int n = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOACPIPlatformDevice"), &it) != KERN_SUCCESS) return 0;
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        io_name_t nm; IORegistryEntryGetName(s, nm);
        BOOL want = !strcmp(nm, "HIDD") || (all && (!strcmp(nm, "WMIV") || !strcmp(nm, "PS2K") || !strcmp(nm, "EC0")));
        if (!want) {   // also match Intel HID by _HID, whatever the ACPI name
            CFTypeRef p = IORegistryEntryCreateCFProperty(s, CFSTR("name"), kCFAllocatorDefault, 0);
            if (p && CFGetTypeID(p) == CFDataGetTypeID()) {
                NSString *h = [[NSString alloc] initWithData:(__bridge NSData *)p encoding:NSASCIIStringEncoding];
                h = [h stringByTrimmingCharactersInSet:[NSCharacterSet controlCharacterSet]];
                want = [@[@"INTC10CB", @"INTC1077", @"INTC1070", @"INTC1051", @"INT33D5"] containsObject:h];
            }
            if (p) CFRelease(p);
        }
        if (want) {
            io_object_t note;
            if (IOServiceAddInterestNotification(gPort, s, kIOGeneralInterest, acpiCb, strdup(nm), &note) == KERN_SUCCESS) {
                n++; say(@"listening for ACPI Notify on %s", nm);
            }
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    return n;
}

static CGEventRef tapCb(CGEventTapProxy p, CGEventType t, CGEventRef e, void *u) {
    if (t == kCGEventTapDisabledByTimeout || t == kCGEventTapDisabledByUserInput) { if (gTap) CGEventTapEnable(gTap, true); return e; }
    if (gKeyWatch) {
        if (t == kCGEventKeyDown || t == kCGEventKeyUp || t == kCGEventFlagsChanged)
            say(@"key code %lld (0x%llx) %s", CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode),
                CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode),
                t == kCGEventKeyDown ? "down" : t == kCGEventKeyUp ? "up" : "flags");
        else if ((int)t == (int)NSEventTypeSystemDefined) {
            NSEvent *ev = [NSEvent eventWithCGEvent:e];
            if (ev.subtype == 8)
                say(@"system key NX type %ld %s", (long)((ev.data1 & 0xFFFF0000) >> 16), ((ev.data1 & 0xFF00) >> 8) == 0xA ? "down" : "up");
        }
        return e;
    }
    if (t != kCGEventKeyDown && t != kCGEventKeyUp) return e;
    int64_t kc = CGEventGetIntegerValueField(e, kCGKeyboardEventKeycode);
    if (kc != KC_F20 && !(gAirplane && kc == KC_F19)) return e;
    if (gWatch) { say(@"key %s %s", kc == KC_F20 ? "F20" : "F19", t == kCGEventKeyDown ? "down" : "up"); return e; }
    if (t == kCGEventKeyDown && !CGEventGetIntegerValueField(e, kCGKeyboardEventAutorepeat))
        doAction(kc == KC_F20 ? 1 : 2);
    return NULL;   // swallowed (ignored by the system for a listen-only tap)
}

static BOOL makeTap(void) {
    CGEventMask m = CGEventMaskBit(kCGEventKeyDown) | CGEventMaskBit(kCGEventKeyUp);
    if (gKeyWatch) {
        m |= CGEventMaskBit(kCGEventFlagsChanged) | CGEventMaskBit(NSEventTypeSystemDefined);
        gTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, m, tapCb, NULL);
        if (!gTap) return NO;
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(NULL, gTap, 0), kCFRunLoopCommonModes);
        CGEventTapEnable(gTap, true);
        say(@"key watch active (listen-only)");
        return YES;
    }
    const char *mode = "filter (Accessibility)";
    gTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionDefault, m, tapCb, NULL);
    if (!gTap) { gTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap, kCGEventTapOptionListenOnly, m, tapCb, NULL); mode = "listen-only (Input Monitoring)"; }
    if (!gTap) return NO;
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(NULL, gTap, 0), kCFRunLoopCommonModes);
    CGEventTapEnable(gTap, true);
    say(@"key tap active: %s", mode);
    return YES;
}

static void status(void) {
    AudioObjectID dev = defaultInput();
    if (dev != kAudioObjectUnknown)
        printf("mic: '%s' mute-prop=%d input-volume=%.2f\n", devName(dev).UTF8String, micMuteGet(dev), micVolGet(dev));
    else printf("mic: no default input\n");
    if (gAirplane) {
        CWInterface *i = wifiIf();
        printf("wifi: %s power=%d\n", i.interfaceName.UTF8String ?: "none", wifiGet());
        if (gUseBT) printf("bluetooth: power=%d\n", btGet()); else printf("bluetooth: skipped (--nobt)\n");
        gPort = IONotificationPortCreate(kIOMainPortDefault);
        printf("HIDD listeners: %d\n", watchAcpi(NO));
    }
    printf("key tap possible: filter=%d listen=%d\n", CGPreflightPostEventAccess(), CGPreflightListenEventAccess());
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        uint32_t sz = sizeof gSelf; _NSGetExecutablePath(gSelf, &sz);
        const char *cmd = NULL; const char *val = NULL;
        for (int i = 1; i < argc; i++) {
            if (!strcmp(argv[i], "--nobt")) gUseBT = NO;
            else if (!strcmp(argv[i], "--nonotify")) gNotify = NO;
            else if (!strcmp(argv[i], "--airplane")) gAirplane = YES;
            else if (!strcmp(argv[i], "--keywatch")) gKeyWatch = YES;
            else if (!strcmp(argv[i], "--bt-set") && i + 1 < argc) { cmd = argv[i]; val = argv[++i]; }
            else cmd = argv[i];
        }
        if (cmd && !strcmp(cmd, "--bt-get")) { printf("%d\n", IOBluetoothPreferenceGetControllerPowerState()); return 0; }
        if (cmd && !strcmp(cmd, "--bt-set")) { IOBluetoothPreferenceSetControllerPowerState(atoi(val) ? 1 : 0); usleep(500000); return 0; }
        if (cmd && !strcmp(cmd, "--status")) { status(); return 0; }
        if (cmd && !strcmp(cmd, "--mic-toggle")) { gNotify = NO; micToggle(); return 0; }
        if (cmd && !strcmp(cmd, "--airplane-toggle")) { gNotify = NO; airplaneToggle(); return 0; }
        if (cmd && strcmp(cmd, "--watch")) { fprintf(stderr, "unknown option %s\n", cmd); return 2; }
        gWatch = cmd != NULL;
        if (gWatch) gAirplane = YES;   // --watch shows HIDD/WMIV/PS2K/EC0 notifies too

        gQ = dispatch_queue_create("hpfnkeys", DISPATCH_QUEUE_SERIAL);
        gPort = IONotificationPortCreate(kIOMainPortDefault);
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(gPort), kCFRunLoopDefaultMode);
        if (gAirplane && !gKeyWatch && !watchAcpi(gWatch)) say(@"WARNING: no Intel HID (HIDD) ACPI device found - airplane key unavailable");
        if (!makeTap()) {
            if (gKeyWatch) { say(@"key watch needs Input Monitoring for the app running this (Terminal)"); return 1; }
            say(@"key tap unavailable - grant Accessibility to %s (retrying every 30 s)", gSelf);
            dispatch_source_t tm = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
            dispatch_source_set_timer(tm, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC), 30 * NSEC_PER_SEC, NSEC_PER_SEC);
            dispatch_source_set_event_handler(tm, ^{ if (!gTap && makeTap()) dispatch_source_cancel(tm); });
            dispatch_resume(tm);
        }
        say(@"%s v1.1 (mic=F20 airplane=%d bt=%d notify=%d)", gKeyWatch ? "keywatch" : gWatch ? "watching" : "running", gAirplane, gAirplane && gUseBT, gNotify);
        CFRunLoopRun();
    }
    return 0;
}
