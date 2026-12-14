// Read Arc display MMIO (BAR0) registers through XeNative's UserClient selector 18 (read-only).
// usage: xeregread <hex-offset> [...]
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
int main(int argc, char **argv) {
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching("XeNative"));
    if (!s) s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("XeNative"));
    if (!s) { fprintf(stderr, "XeNative service not found\n"); return 1; }
    io_connect_t c; kern_return_t kr = IOServiceOpen(s, mach_task_self(), 0, &c);
    if (kr) { fprintf(stderr, "IOServiceOpen 0x%x\n", kr); return 1; }
    for (int i = 1; i < argc; i++) {
        uint64_t in[2] = { strtoull(argv[i], 0, 16), 1 }, out[16] = {0}; uint32_t n = 1;
        kr = IOConnectCallScalarMethod(c, 18, in, 2, out, &n);
        if (kr) printf("0x%05llx  ERR 0x%x\n", in[0], kr); else printf("0x%05llx  0x%08llx\n", in[0], out[0]);
    }
    IOServiceClose(c); return 0;
}
