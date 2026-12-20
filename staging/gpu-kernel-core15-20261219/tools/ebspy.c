// ebspy.dylib: DYLD_INSERT_LIBRARIES interposer counting DRM_IOCTL_I915_GEM_EXECBUFFER2(_WR) calls that returned.
// hostrace's producer reads xg_ebspy_done via dlsym to check "was my execbuffer in the kernel when
// waitUntilScheduled returned?". build: clang -dynamiclib -O2 -o ebspy.dylib ebspy.c
#include <sys/ioctl.h>
#include <stdarg.h>
#include <stdatomic.h>
_Atomic unsigned long xg_ebspy_done, xg_ebspy_begun;
static int my_ioctl(int fd, unsigned long cmd, ...) {
    va_list ap; va_start(ap, cmd); void *arg = va_arg(ap, void *); va_end(ap);
    int eb = (cmd & 0xffff) == 0x6469;  /* 'd' group, nr 0x40 + DRM_I915_GEM_EXECBUFFER2 (0x29) */
    if (eb) atomic_fetch_add(&xg_ebspy_begun, 1);
    int r = ioctl(fd, cmd, arg);
    if (eb) atomic_fetch_add(&xg_ebspy_done, 1);
    return r;
}
__attribute__((used, section("__DATA,__interpose"))) static struct { const void *n, *o; } interp[] = { { (const void *)my_ioctl, (const void *)ioctl } };
