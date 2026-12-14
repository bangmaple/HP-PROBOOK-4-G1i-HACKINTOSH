#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <sys/time.h>
#include <sys/sysctl.h>
#include <mach/mach_time.h>
#include <CoreFoundation/CoreFoundation.h>
typedef struct IOReportSubscriptionRef *IOReportSubscriptionRef;
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
extern IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t);
extern int IOReportChannelGetFormat(CFDictionaryRef);
int main(int argc, char **argv) {
  int ms = argc > 1 ? atoi(argv[1]) : 1000, n = argc > 2 ? atoi(argv[2]) : 10;
  int64_t tsc = 0; size_t sz = sizeof tsc; sysctlbyname("machdep.tsc.frequency", &tsc, &sz, NULL, 0);
  mach_timebase_info_data_t tb; mach_timebase_info(&tb);
  CFDictionaryRef ch = IOReportCopyChannelsInGroup(CFSTR("pmtelemetry_cpu"), NULL, 0, 0, 0);
  CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(NULL, 0, ch), sub = NULL;
  IOReportSubscriptionRef sr = IOReportCreateSubscription(NULL, m, &sub, 0, NULL);
  CFDictionaryRef prev = IOReportCreateSamples(sr, sub, NULL); uint64_t tp = mach_absolute_time();
  double t0 = 0;
  for (int i = 0; i < n; i++) {
    usleep(ms * 1000);
    CFDictionaryRef cur = IOReportCreateSamples(sr, sub, NULL); uint64_t tc = mach_absolute_time();
    CFDictionaryRef d = IOReportCreateSamplesDelta(prev, cur, NULL); CFRelease(prev); prev = cur;
    double dt = (tc - tp) * (double)tb.numer / tb.denom * 1e-9; tp = tc; t0 += dt;
    double gtc0=0, pkg=0, pp0=0, gt=0, c0=0, pc2=0, pc6=0, pc8=0, pc10=0; char lim[300] = "";
    CFArrayRef arr = CFDictionaryGetValue(d, CFSTR("IOReportChannels"));
    for (CFIndex k = 0; k < CFArrayGetCount(arr); k++) {
      CFDictionaryRef c = CFArrayGetValueAtIndex(arr, k);
      if (IOReportChannelGetFormat(c) != 1) continue;
      char nm[128] = "", g[64] = ""; CFStringRef s;
      if ((s = IOReportChannelGetChannelName(c))) CFStringGetCString(s, nm, sizeof nm, kCFStringEncodingUTF8);
      if ((s = IOReportChannelGetSubGroup(c))) CFStringGetCString(s, g, sizeof g, kCFStringEncodingUTF8);
      double x = (double)IOReportSimpleGetIntegerValue(c, 0);
      if (!strcmp(nm, "MSR_IA32_PKG_ENERGY_STATUS")) pkg = x;
      else if (!strcmp(nm, "MSR_IA32_PP0_ENERGY_STATUS")) pp0 = x;
      else if (!strcmp(nm, "MSR_IA32_PP1_ENERGY_STATUS")) gt = x;
      else if (!strcmp(nm, "MSR_IA32_PKG_IA_C0_ANY")) c0 = x;
      else if (!strcmp(nm, "MSR_IA32_PKG_C2_RESIDENCY")) pc2 = x; else if (!strcmp(nm, "MSR_IA32_PKG_GT_C0_ANY")) gtc0 = x;
      else if (!strcmp(nm, "MSR_IA32_PKG_C6_RESIDENCY")) pc6 = x;
      else if (!strcmp(nm, "MSR_IA32_PKG_C8_RESIDENCY")) pc8 = x;
      else if (!strcmp(nm, "MSR_IA32_PKG_C10_RESIDENCY")) pc10 = x;
      else if (!strcmp(g, "msr limits") && x > 0 && !strncmp(nm, "CPU LIMIT ", 10) && strlen(lim) < 250) { if (lim[0]) strcat(lim, ","); strcat(lim, nm + 10); }
    }
    CFRelease(d);
    double T = dt * tsc;
    printf("t=%5.1f pkg=%5.1fW pp0=%5.1fW gt=%4.1fW c0any=%3.0f%% pc2=%4.1f%% pc6=%.1f%% pc8=%.1f%% pc10=%.1f%% gtc0=%.0f%% lim=%s\n", t0,
      pkg/16384/dt, pp0/16384/dt, gt/16384/dt, c0/T*100, pc2/T*100, pc6/T*100, pc8/T*100, pc10/T*100, gtc0/T*100, lim[0]?lim:"-");
    fflush(stdout);
  }
  return 0;
}
