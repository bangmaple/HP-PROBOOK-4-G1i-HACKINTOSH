// acpinotify-watch - print ACPI Notify() messages that macOS delivers to IOACPIPlatformDevice nubs.
// Read-only: registers IOKit general-interest notifications (no root, no TCC needed).
//   acpinotify-watch [name ...]   (default: all ACPI device nubs)
// Output: <time> <ACPI name> <_HID/name prop> msg=0x... arg=0x...
#include <IOKit/IOKitLib.h>
#include <IOKit/IOMessage.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <sys/time.h>

static IONotificationPortRef port;
static int nfilter; static char **filter;

static void stamp(char *b, size_t n) {
    struct timeval tv; gettimeofday(&tv, NULL); struct tm tm; localtime_r(&tv.tv_sec, &tm);
    size_t l = strftime(b, n, "%H:%M:%S", &tm); snprintf(b + l, n - l, ".%03d", (int)(tv.tv_usec / 1000));
}

static void cb(void *ref, io_service_t svc, natural_t type, void *arg) {
    char t[32]; stamp(t, sizeof t);
    printf("%s %-6s msg=0x%08x arg=%p%s\n", t, (const char *)ref, type, arg,
           type == 0xe0000310 ? "" : "");
    fflush(stdout);
}

int main(int argc, char **argv) {
    nfilter = argc - 1; filter = argv + 1;
    port = IONotificationPortCreate(kIOMainPortDefault);
    CFRunLoopAddSource(CFRunLoopGetCurrent(), IONotificationPortGetRunLoopSource(port), kCFRunLoopDefaultMode);
    io_iterator_t it;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOACPIPlatformDevice"), &it) != KERN_SUCCESS) return 1;
    io_service_t s; int n = 0;
    while ((s = IOIteratorNext(it))) {
        io_name_t nm; IORegistryEntryGetName(s, nm);
        int ok = nfilter == 0;
        for (int i = 0; i < nfilter; i++) if (!strcmp(nm, filter[i])) ok = 1;
        if (ok) {
            io_object_t note;
            if (IOServiceAddInterestNotification(port, s, kIOGeneralInterest, cb, strdup(nm), &note) == KERN_SUCCESS) n++;
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    char t[32]; stamp(t, sizeof t);
    printf("%s watching %d ACPI nubs; press keys now (Ctrl-C to stop)\n", t, n); fflush(stdout);
    CFRunLoopRun();
    return 0;
}
