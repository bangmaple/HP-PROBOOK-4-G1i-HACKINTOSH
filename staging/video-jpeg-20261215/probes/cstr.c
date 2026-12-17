// cstr: print C strings of a dyld-shared-cache image (dlopen it, walk __TEXT sections of type cstring)
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/getsect.h>
#include <stdio.h>
#include <string.h>
int main(int c, char **v) {
  for (int a = 1; a < c; a++) {
    if (!dlopen(v[a], RTLD_LAZY)) { fprintf(stderr, "dlopen %s: %s\n", v[a], dlerror()); continue; }
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
      if (strcmp(_dyld_get_image_name(i), v[a])) continue;
      const struct mach_header_64 *h = (const void *)_dyld_get_image_header(i);
      const char *secs[] = {"__cstring", "__oslogstring", "__const", "__objc_methname", "__objc_classname"};
      for (int s = 0; s < 5; s++) {
        unsigned long sz = 0; uint8_t *p = getsectiondata(h, "__TEXT", secs[s], &sz);
        if (!p) continue;
        for (unsigned long o = 0; o < sz;) {
          size_t l = strnlen((char *)p + o, sz - o);
          if (l >= 4) { int ok = 1; for (size_t k = 0; k < l; k++) if (p[o+k] < 32 || p[o+k] > 126) { ok = 0; break; } if (ok) printf("%s\n", p + o); }
          o += l + 1;
        }
      }
    }
  }
}
