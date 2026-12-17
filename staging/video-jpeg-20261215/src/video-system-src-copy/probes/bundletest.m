#import <Foundation/Foundation.h>
#import <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
int main(int argc, char **argv) { @autoreleasepool {

  OSStatus (*f)(CFURLRef) = dlsym(RTLD_DEFAULT, "VTRegisterVideoDecoderBundleDirectory");
  NSURL *u = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
  printf("VTRegisterVideoDecoderBundleDirectory -> %d\n", (int)f((__bridge CFURLRef)u));
  printf("after:  HW avc1=%d (key present) hvc1=%d (key absent)\n", VTIsHardwareDecodeSupported('avc1'), VTIsHardwareDecodeSupported('hvc1'));
  return 0; } }
