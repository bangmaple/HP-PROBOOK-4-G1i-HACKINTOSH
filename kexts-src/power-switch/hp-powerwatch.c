/* hp-powerwatch: print the providing power source ("ac" / "batt") once at start and again on every change.
   Event-driven via IOPSNotificationCreateRunLoopSource (powerd posts it the moment it switches source),
   so the tune daemon reacts in milliseconds instead of polling pmset every 15 s.
   Duplicate notifications (charge % updates on AC fire the same callback) are suppressed.
   Output is line-buffered: "<epoch_ms> ac|batt|ups"
   Build: clang -O2 -Wall -mmacosx-version-min=13.0 -framework IOKit -framework CoreFoundation \
          -o hp-powerwatch hp-powerwatch.c
   Flags: --once  print the current source and exit. */
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/ps/IOPowerSources.h>
#include <IOKit/ps/IOPSKeys.h>
#include <stdio.h>
#include <string.h>
#include <sys/time.h>
#include <signal.h>

static char gLast[8] = "";

static const char *current_source(void) {
    CFTypeRef blob = IOPSCopyPowerSourcesInfo();
    const char *r = "unknown";
    if (blob) {
        CFStringRef t = IOPSGetProvidingPowerSourceType(blob);
        if (t) {
            if (CFEqual(t, CFSTR(kIOPMACPowerKey))) r = "ac";
            else if (CFEqual(t, CFSTR(kIOPMBatteryPowerKey))) r = "batt";
            else if (CFEqual(t, CFSTR(kIOPMUPSPowerKey))) r = "ups";
        }
        CFRelease(blob);
    }
    return r;
}

static void emit(int force) {
    const char *s = current_source();
    if (!force && strcmp(s, gLast) == 0) return;
    strncpy(gLast, s, sizeof gLast - 1);
    struct timeval tv; gettimeofday(&tv, NULL);
    printf("%lld %s\n", (long long)tv.tv_sec * 1000 + tv.tv_usec / 1000, s);
    fflush(stdout);
}

static void cb(void *ctx) { (void)ctx; emit(0); }

int main(int argc, char **argv) {
    signal(SIGPIPE, SIG_DFL);          /* reader gone -> exit quietly */
    setvbuf(stdout, NULL, _IOLBF, 0);
    if (argc > 1 && strcmp(argv[1], "--once") == 0) { emit(1); return 0; }
    CFRunLoopSourceRef src = IOPSNotificationCreateRunLoopSource(cb, NULL);
    if (!src) { fprintf(stderr, "hp-powerwatch: IOPSNotificationCreateRunLoopSource failed\n"); return 1; }
    CFRunLoopAddSource(CFRunLoopGetCurrent(), src, kCFRunLoopDefaultMode);
    emit(1);
    CFRunLoopRun();
    return 0;
}
