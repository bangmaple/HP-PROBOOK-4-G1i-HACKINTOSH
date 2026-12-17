/* DYLD_INSERT_LIBRARIES interposer: counts DRM_IOCTL_SYNCOBJ_DESTROY results in this process and prints them at exit.
 * EINVAL here is exactly what XeGfx core-idrfix logs as "idr_remove: item N not allocated" (the kernel log line is
 * capped at 8 per boot, so this count is the reliable measure). Read-only: it never changes an ioctl. */
#include <errno.h>
#include <stdarg.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>
#include <sys/stat.h>

#define SYNCOBJ_DESTROY 0xc00864c0UL  /* DRM_IOWR(0xC0, struct drm_syncobj_destroy{u32 handle,pad}) */
#define SYNCOBJ_CREATE  0xc00864bfUL

static _Atomic unsigned n_ok, n_einval, n_other, n_create;

static int my_ioctl(int fd, unsigned long req, ...)
{
    va_list ap; void *arg;
    va_start(ap, req); arg = va_arg(ap, void *); va_end(ap);
    int r = ioctl(fd, req, arg);
    int e = errno;
    if (req == SYNCOBJ_DESTROY) {
        uint32_t h = arg ? *(uint32_t *)arg : 0;
        if (r == 0) n_ok++;
        else if (e == EINVAL) {
            n_einval++;
            if (getenv("DESTROYCOUNT_VERBOSE")) {
                struct stat st; fstat(fd, &st);
                fprintf(stderr, "destroycount: SYNCOBJ_DESTROY fd %d (rdev %#x) handle %u -> EINVAL\n", fd, (unsigned)st.st_rdev, h);
            }
        } else n_other++;
    } else if (req == SYNCOBJ_CREATE && r == 0) n_create++;
    errno = e;
    return r;
}

__attribute__((used)) static struct { const void *rep, *orig; } interposers[] __attribute__((section("__DATA,__interpose"))) = {
    { (const void *)my_ioctl, (const void *)ioctl },
};

__attribute__((destructor)) static void report(void)
{
    fprintf(stderr, "destroycount: pid %d syncobj create ok %u | destroy ok %u, EINVAL(not allocated) %u, other errors %u\n",
            getpid(), n_create, n_ok, n_einval, n_other);
}
