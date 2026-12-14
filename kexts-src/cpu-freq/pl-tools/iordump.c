// dump all pmtelemetry_cpu simple channels: delta over interval, non-per-cpu ones only (plus summary)
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <CoreFoundation/CoreFoundation.h>
typedef struct IOReportSubscriptionRef *IOReportSubscriptionRef;
extern CFDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
extern CFDictionaryRef IOReportCopyAllChannels(uint64_t, uint64_t);
extern IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef);
extern CFStringRef IOReportChannelGetGroup(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t);
extern int IOReportChannelGetFormat(CFDictionaryRef);
static void dump(CFDictionaryRef d, int all, const char *flt) {
  CFArrayRef arr = CFDictionaryGetValue(d, CFSTR("IOReportChannels")); if (!arr) return;
  for (CFIndex i = 0; i < CFArrayGetCount(arr); i++) {
    CFDictionaryRef c = CFArrayGetValueAtIndex(arr, i);
    char n[160]="", g[80]="", G[80]="";
    CFStringRef s;
    if ((s = IOReportChannelGetChannelName(c))) CFStringGetCString(s, n, sizeof n, kCFStringEncodingUTF8);
    if ((s = IOReportChannelGetSubGroup(c))) CFStringGetCString(s, g, sizeof g, kCFStringEncodingUTF8);
    if ((s = IOReportChannelGetGroup(c))) CFStringGetCString(s, G, sizeof G, kCFStringEncodingUTF8);
    if (flt && !strstr(n, flt) && !strstr(g, flt) && !strstr(G, flt)) continue;
    int f = IOReportChannelGetFormat(c);
    if (f == 1) printf("%s | %s | %s = %lld\n", G, g, n, (long long)IOReportSimpleGetIntegerValue(c, 0));
    else if (all) printf("%s | %s | %s (fmt %d)\n", G, g, n, f);
  }
}
int main(int argc, char **argv) {
  const char *grp = argc > 1 ? argv[1] : "pmtelemetry_cpu"; int ms = argc > 2 ? atoi(argv[2]) : 2000;
  const char *flt = argc > 3 ? argv[3] : NULL;
  CFDictionaryRef ch;
  if (!strcmp(grp, "ALL")) { ch = IOReportCopyAllChannels(0,0); dump(ch, 1, flt); return 0; }
  CFStringRef g = CFStringCreateWithCString(NULL, grp, kCFStringEncodingUTF8);
  ch = IOReportCopyChannelsInGroup(g, NULL, 0, 0, 0); if (!ch) { puts("no group"); return 1; }
  CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(NULL, 0, ch), sub = NULL;
  IOReportSubscriptionRef sr = IOReportCreateSubscription(NULL, m, &sub, 0, NULL);
  if (!sr) { puts("no sub"); return 1; }
  CFDictionaryRef a = IOReportCreateSamples(sr, sub, NULL);
  if (ms == 0) { dump(a, 1, flt); return 0; }
  usleep(ms*1000);
  CFDictionaryRef b = IOReportCreateSamples(sr, sub, NULL);
  CFDictionaryRef d = IOReportCreateSamplesDelta(a, b, NULL);
  printf("# delta over %d ms\n", ms); dump(d, 1, flt);
  return 0;
}
