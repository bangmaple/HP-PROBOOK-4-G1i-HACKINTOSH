/* Read-only probe: maps an IOAudioEngine's status buffer (kIOAudioStatusBuffer=0)
 * and prints fCurrentLoopCount / fLastLoopTime / fEraseHeadSampleFrame over time.
 * Does NOT start/stop the engine. Usage: vhda-engine-status [seconds] [interval_ms] */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
typedef struct { uint32_t ver; volatile uint32_t loop; volatile uint64_t last; volatile uint32_t erase; } St;
int main(int argc, char **argv) {
  double secs = argc > 1 ? atof(argv[1]) : 5; int ms = argc > 2 ? atoi(argv[2]) : 200;
  mach_timebase_info_data_t tb; mach_timebase_info(&tb);
  io_iterator_t it; IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAudioEngine"), &it);
  io_service_t s;
  while ((s = IOIteratorNext(it))) {
    char uid[256] = "?"; CFTypeRef p = IORegistryEntryCreateCFProperty(s, CFSTR("IOAudioEngineGlobalUniqueID"), 0, 0);
    if (p) { CFStringGetCString(p, uid, sizeof uid, kCFStringEncodingUTF8); CFRelease(p); }
    int state = -1; p = IORegistryEntryCreateCFProperty(s, CFSTR("IOAudioEngineState"), 0, 0);
    if (p) { CFNumberGetValue(p, kCFNumberIntType, &state); CFRelease(p); }
    io_connect_t c; kern_return_t kr = IOServiceOpen(s, mach_task_self(), 0, &c);
    if (kr) { printf("%s state=%d open failed 0x%x\n", uid, state, kr); IOObjectRelease(s); continue; }
    mach_vm_address_t a = 0; mach_vm_size_t sz = 0;
    kr = IOConnectMapMemory64(c, 0, mach_task_self(), &a, &sz, kIOMapAnywhere | kIOMapReadOnly);
    if (kr) { printf("%s state=%d map failed 0x%x\n", uid, state, kr); IOServiceClose(c); IOObjectRelease(s); continue; }
    St *st = (St *)a; uint32_t l0 = st->loop; uint64_t t0 = mach_absolute_time();
    printf("== %s state=%d ver=%u\n", uid, state, st->ver);
    for (double el = 0; el <= secs; el += ms / 1000.0) {
      uint64_t now = mach_absolute_time();
      double age = st->last ? (double)(now - st->last) * tb.numer / tb.denom / 1e6 : -1;
      printf("t=%6.2fs loop=%u (+%u) lastLoopAge=%.1fms erase=%u\n",
             (double)(now - t0) * tb.numer / tb.denom / 1e9, st->loop, st->loop - l0, age, st->erase);
      usleep(ms * 1000);
    }
    IOConnectUnmapMemory64(c, 0, mach_task_self(), a); IOServiceClose(c); IOObjectRelease(s);
  }
  return 0;
}
