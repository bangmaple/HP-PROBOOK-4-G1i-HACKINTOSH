// shtest SRC.metal FUNC : compile a Metal source with the GB_DRIVER driver and make a compute pipeline from FUNC.
#import <Metal/Metal.h>
#import "xemtl_load.h"
int main(int argc, char **argv) { @autoreleasepool {
    if (argc < 3) return 2;
    id<MTLDevice> d = xemtl_device(); NSError *e = nil;
    NSString *src = [NSString stringWithContentsOfFile:@(argv[1]) encoding:NSUTF8StringEncoding error:&e];
    id<MTLLibrary> l = [d newLibraryWithSource:src options:nil error:&e];
    if (!l) { printf("library failed: %s\n", e.description.UTF8String); return 1; }
    id<MTLComputePipelineState> p = [d newComputePipelineStateWithFunction:[l newFunctionWithName:@(argv[2])] error:&e];
    printf("%s: %s\n", argv[2], p ? "OK" : e.description.UTF8String); return p ? 0 : 1; } }
