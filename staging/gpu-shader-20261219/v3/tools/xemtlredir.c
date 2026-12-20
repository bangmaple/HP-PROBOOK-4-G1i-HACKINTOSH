// xemtlredir.dylib (TEST ONLY, never installed): DYLD_INSERT_LIBRARIES into a test Chrome so that Metal's dlopen of the
// installed XeMTLDriver loads XEMTL_REDIRECT=<patched copy> instead. Lets a staged XeMTL patch run in real Chrome
// without installing it (needs dyld env vars to reach the GPU helper: AMFI is off on this machine).
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#define DYLD_INTERPOSE(_r, _o) __attribute__((used)) static struct { const void *r, *o; } _interpose_##_o \
  __attribute__((section("__DATA,__interpose"))) = { (const void *)(unsigned long)&_r, (const void *)(unsigned long)&_o };
static const char *STOCK = "/Library/GPUBundles/XeMTLDriver.bundle/Contents/MacOS/XeMTLDriver";
static void *my_dlopen(const char *path, int mode) {
  const char *r = getenv("XEMTL_REDIRECT");
  if (path && r && *r && strcmp(path, STOCK) == 0) {
    fprintf(stderr, "xemtlredir: %s -> %s\n", path, r);
    path = r;
  }
  return dlopen(path, mode);
}
DYLD_INTERPOSE(my_dlopen, dlopen)
// NSBundle finds the principal class among the classes of the image loaded from the bundle's executable path.
extern const char **objc_copyClassNamesForImage(const char *image, unsigned int *outCount);
static const char **my_copy_names(const char *image, unsigned int *n) {
  const char *r = getenv("XEMTL_REDIRECT");
  if (image && r && *r && strcmp(image, STOCK) == 0) image = r;
  return objc_copyClassNamesForImage(image, n);
}
DYLD_INTERPOSE(my_copy_names, objc_copyClassNamesForImage)
// ... and NSBundle/Metal map a class back to its bundle through its image path.
extern const char *class_getImageName(void *cls);
static const char *my_image_name(void *cls) {
  const char *n = class_getImageName(cls), *r = getenv("XEMTL_REDIRECT");
  return (n && r && *r && strcmp(n, r) == 0) ? STOCK : n;
}
DYLD_INTERPOSE(my_image_name, class_getImageName)
#include <mach-o/dyld.h>
static int my_dladdr(const void *a, Dl_info *i) {
  int ok = dladdr(a, i); const char *r = getenv("XEMTL_REDIRECT");
  if (ok && i->dli_fname && r && *r && strcmp(i->dli_fname, r) == 0) i->dli_fname = STOCK;
  return ok;
}
DYLD_INTERPOSE(my_dladdr, dladdr)
