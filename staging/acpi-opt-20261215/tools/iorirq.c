// iorirq: read-only per-driver interrupt statistics from IOReport
// ("Interrupt Statistics (by index)"), no root needed.
// Usage: iorirq [interval_ms] [samples] [min_per_sec]
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <mach/mach_time.h>
#include <CoreFoundation/CoreFoundation.h>
typedef struct IOReportSubscriptionRef *IOReportSubscriptionRef;
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
extern IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef);
extern CFStringRef IOReportChannelGetDriverName(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t);
extern int IOReportChannelGetFormat(CFDictionaryRef);
static void cs(CFStringRef s, char *b, size_t n) { b[0] = 0; if (s) CFStringGetCString(s, b, n, kCFStringEncodingUTF8); }
int main(int argc, char **argv) {
  int ms = argc > 1 ? atoi(argv[1]) : 2000, n = argc > 2 ? atoi(argv[2]) : 3;
  double minps = argc > 3 ? atof(argv[3]) : 50;
  mach_timebase_info_data_t tb; mach_timebase_info(&tb);
  CFDictionaryRef ch = IOReportCopyChannelsInGroup(CFSTR("Interrupt Statistics (by index)"), NULL, 0, 0, 0);
  if (!ch) { fprintf(stderr, "no interrupt statistics group\n"); return 1; }
  CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(NULL, 0, ch), sub = NULL;
  IOReportSubscriptionRef sr = IOReportCreateSubscription(NULL, m, &sub, 0, NULL);
  if (!sr) { fprintf(stderr, "subscription failed\n"); return 1; }
  CFDictionaryRef prev = IOReportCreateSamples(sr, sub, NULL); uint64_t tp = mach_absolute_time();
  for (int i = 0; i < n; i++) {
    usleep(ms * 1000);
    CFDictionaryRef cur = IOReportCreateSamples(sr, sub, NULL); uint64_t tc = mach_absolute_time();
    CFDictionaryRef d = IOReportCreateSamplesDelta(prev, cur, NULL); CFRelease(prev); prev = cur;
    double dt = (tc - tp) * (double)tb.numer / tb.denom * 1e-9; tp = tc;
    printf("--- sample %d (%.2f s): rates per second >= %.0f\n", i + 1, dt, minps);
    CFArrayRef arr = CFDictionaryGetValue(d, CFSTR("IOReportChannels"));
    for (CFIndex k = 0; arr && k < CFArrayGetCount(arr); k++) {
      CFDictionaryRef c = CFArrayGetValueAtIndex(arr, k);
      if (IOReportChannelGetFormat(c) != 1) continue;
      char nm[160], g[96], drv[192];
      cs(IOReportChannelGetChannelName(c), nm, sizeof nm);
      cs(IOReportChannelGetSubGroup(c), g, sizeof g);
      cs(IOReportChannelGetDriverName(c), drv, sizeof drv);
      if (!strstr(nm, "Count") && !strstr(nm, "wakeups") && !strstr(nm, "idle exits")) continue;
      double r = IOReportSimpleGetIntegerValue(c, 0) / dt;
      if (r >= minps) printf("%10.0f/s  %-40s %-22s %s\n", r, drv, g, nm);
    }
    CFRelease(d); fflush(stdout);
  }
  return 0;
}
