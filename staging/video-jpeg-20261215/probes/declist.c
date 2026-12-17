#include <VideoToolbox/VideoToolbox.h>
#include <stdio.h>
extern OSStatus VTCopyVideoDecoderList(CFDictionaryRef, CFArrayRef *);
int main(void) {
  CFArrayRef l = NULL; VTCopyVideoDecoderList(NULL, &l); if (!l) return 1;
  for (CFIndex i = 0; i < CFArrayGetCount(l); i++) { CFDictionaryRef d = CFArrayGetValueAtIndex(l, i); CFShow(d); }
}
