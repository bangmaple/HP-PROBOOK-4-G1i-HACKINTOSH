// SPDX-License-Identifier: MIT
// hooktest <libxevtcompute.dylib>: the VTDecoderXPCService registry takeover, run in THIS process only (no GPU, no
// decode): XeCompute_HookSelfTest(7) points prores.afterburner, prores and mp4v at the library's wrappers in this
// process's own copy of CoreMedia's decoder registry. Expect 3.
#include <dlfcn.h>
#include <stdio.h>
int main(int argc, char **argv) {
  void *h = argc > 1 ? dlopen(argv[1], RTLD_NOW | RTLD_LOCAL) : NULL;
  int (*t)(int) = h ? (int (*)(int))dlsym(h, "XeCompute_HookSelfTest") : NULL;
  if (!t) { printf("no library/symbol\n"); return 2; }
  int n = t(7), again = t(7);
  printf("registry items taken over: %d (second pass %d; expect 3/3)\n", n, again);
  return n == 3 && again == 3 ? 0 : 1;
}
