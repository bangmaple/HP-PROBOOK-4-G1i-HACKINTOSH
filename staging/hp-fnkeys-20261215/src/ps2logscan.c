// ps2logscan 0|1|2 - set VoodooPS2 ApplePS2Keyboard "LogScanCodes" (1 = log key-down scan codes,
// 2 = down+up, 0 = off) through IORegistryEntrySetCFProperty, like RehabMan's ioio. Not persistent.
#include <IOKit/IOKitLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    if (argc != 2) { fprintf(stderr, "usage: ps2logscan 0|1|2\n"); return 2; }
    int v = atoi(argv[1]);
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("ApplePS2Keyboard"));
    if (!s) { fprintf(stderr, "ApplePS2Keyboard not found\n"); return 1; }
    CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &v);
    kern_return_t kr = IORegistryEntrySetCFProperty(s, CFSTR("LogScanCodes"), n);
    CFRelease(n);
    CFTypeRef now = IORegistryEntryCreateCFProperty(s, CFSTR("LogScanCodes"), NULL, 0);
    int cur = -1; if (now) { CFNumberGetValue(now, kCFNumberIntType, &cur); CFRelease(now); }
    IOObjectRelease(s);
    printf("LogScanCodes set %d: kr=0x%x, now %d\n", v, kr, cur);
    return kr == KERN_SUCCESS && cur == v ? 0 : 1;
}
