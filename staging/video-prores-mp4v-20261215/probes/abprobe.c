// abprobe: what Apple's Afterburner ProRes factory does on a Mac without an Afterburner card (no GPU work)
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdio.h>
int main(void) {
  void *h = dlopen("/System/Library/Video/Plug-Ins/AppleAfterburnerProResDecoder.bundle/Contents/MacOS/AppleAfterburnerProResDecoder", RTLD_NOW);
  if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }
  int (*f)(unsigned, CFAllocatorRef, void **) = dlsym(h, "Afterburner_VTDecoder_CreateInstance");
  void *d = NULL; int r = f ? f('apcn', NULL, &d) : -1;
  printf("Afterburner_VTDecoder_CreateInstance('apcn') -> %d, object %p\n", r, d);
  if (d) { CFShow(d); CFRelease(d); }
  return 0;
}
