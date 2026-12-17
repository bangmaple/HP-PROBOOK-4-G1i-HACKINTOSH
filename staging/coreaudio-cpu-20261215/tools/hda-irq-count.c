/* Read-only: samples IOReport "Interrupt Statistics (by index)" for a subgroup
 * (default "HDAS") twice and prints per-channel deltas. Usage: hda-irq-count [secs] [subgroup-substr] */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <CoreFoundation/CoreFoundation.h>
typedef struct __IOReportSubscriptionCF *IOReportSubscriptionRef;
extern CFMutableDictionaryRef IOReportCopyChannelsInGroup(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
extern IOReportSubscriptionRef IOReportCreateSubscription(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamples(IOReportSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
extern CFDictionaryRef IOReportCreateSamplesDelta(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
extern CFStringRef IOReportChannelGetSubGroup(CFDictionaryRef);
extern CFStringRef IOReportChannelGetChannelName(CFDictionaryRef);
extern int64_t IOReportSimpleGetIntegerValue(CFDictionaryRef, int32_t);
static const char *want;
static void each(const void *v, void *ctx) {
  CFDictionaryRef ch = v; char sg[128] = "", nm[128] = "";
  CFStringRef s = IOReportChannelGetSubGroup(ch); if (s) CFStringGetCString(s, sg, sizeof sg, kCFStringEncodingUTF8);
  s = IOReportChannelGetChannelName(ch); if (s) CFStringGetCString(s, nm, sizeof nm, kCFStringEncodingUTF8);
  if (!strstr(sg, want)) return;
  printf("%-10s %-52s delta=%lld\n", sg, nm, (long long)IOReportSimpleGetIntegerValue(ch, 0));
}
int main(int argc, char **argv) {
  int secs = argc > 1 ? atoi(argv[1]) : 5; want = argc > 2 ? argv[2] : "HDAS";
  CFMutableDictionaryRef chans = IOReportCopyChannelsInGroup(CFSTR("Interrupt Statistics (by index)"), NULL, 0, 0, 0);
  if (!chans) { fprintf(stderr, "no channels\n"); return 1; }
  CFMutableDictionaryRef sub = NULL;
  IOReportSubscriptionRef s = IOReportCreateSubscription(NULL, chans, &sub, 0, NULL);
  if (!s) { fprintf(stderr, "subscribe failed\n"); return 1; }
  CFDictionaryRef a = IOReportCreateSamples(s, sub, NULL); sleep(secs);
  CFDictionaryRef b = IOReportCreateSamples(s, sub, NULL);
  CFDictionaryRef d = IOReportCreateSamplesDelta(a, b, NULL);
  CFArrayRef arr = CFDictionaryGetValue(d, CFSTR("IOReportChannels"));
  printf("interval %ds\n", secs);
  if (arr) CFArrayApplyFunction(arr, CFRangeMake(0, CFArrayGetCount(arr)), each, NULL);
  return 0;
}
