#include <stdio.h>
#include <unistd.h>
#include <syslog.h>
#include <CoreFoundation/CoreFoundation.h>
__attribute__((visibility("default"))) OSStatus ProbeDummy_CreateInstance(FourCharCode c, CFAllocatorRef a, void **out) {
  uint32_t be = CFSwapInt32HostToBig(c);
  fprintf(stderr, "   [BUNDLE factory called in pid %d (%s) for %.4s -> -12906]\n", getpid(), getprogname(), (char *)&be);
  syslog(LOG_ERR, "VTPROBE BUNDLE factory pid %d %s %.4s", getpid(), getprogname(), (char*)&be);
  return -12906; }
