// DYLD_INSERT_LIBRARIES tracer: ioctl / drmIoctl / mmap on DRM fds (fd kind, cmd nr, result, errno)
#include <stdio.h>
#include <stdarg.h>
#include <errno.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/mman.h>
#define DYLD_INTERPOSE(_r, _o) __attribute__((used)) static struct { const void *r; const void *o; } _i_##_o \
    __attribute__((section("__DATA,__interpose"))) = { (const void *)(unsigned long)&_r, (const void *)(unsigned long)&_o };
#include <IOKit/IOKitLib.h>
static const char *kind(int fd) { struct stat st; if (fstat(fd, &st)) return "?"; return S_ISFIFO(st.st_mode) ? "fifo" : S_ISCHR(st.st_mode) ? "chr" : "other"; }
static int my_ioctl(int fd, unsigned long req, ...) {
    va_list ap; va_start(ap, req); void *a = va_arg(ap, void *); va_end(ap);
    int r = ioctl(fd, req, a); int e = errno;
    if (((req >> 8) & 0xff) == 'd') fprintf(stderr, "[trace] ioctl fd %d(%s) cmd 0x%lx nr 0x%lx -> %d errno %d\n", fd, kind(fd), req, req & 0xff, r, r ? e : 0);
    errno = e; return r; }
static kern_return_t my_IOConnectCallMethod(mach_port_t c, uint32_t sel, const uint64_t *in, uint32_t inCnt, const void *inS, size_t inSC,
    uint64_t *out, uint32_t *outCnt, void *outS, size_t *outSC) {
    kern_return_t kr = IOConnectCallMethod(c, sel, in, inCnt, inS, inSC, out, outCnt, outS, outSC);
    fprintf(stderr, "[trace] IOConnectCallMethod sel %u in[0]=0x%llx in[1]=0x%llx inCnt %u -> kr 0x%x out[0]=0x%llx out[1]=0x%llx\n", sel,
            inCnt > 0 ? in[0] : 0, inCnt > 1 ? in[1] : 0, inCnt, kr, (out && outCnt && *outCnt > 0) ? out[0] : 0, (out && outCnt && *outCnt > 1) ? out[1] : 0);
    return kr; }
static void *my_mmap(void *ad, size_t len, int prot, int fl, int fd, off_t off) {
    void *r = mmap(ad, len, prot, fl, fd, off); int e = errno;
    if (fd >= 0 && r == MAP_FAILED) fprintf(stderr, "[trace] mmap fd %d(%s) len %zu off 0x%llx FAILED errno %d\n", fd, kind(fd), len, (long long)off, e);
    errno = e; return r; }
DYLD_INTERPOSE(my_ioctl, ioctl)
DYLD_INTERPOSE(my_IOConnectCallMethod, IOConnectCallMethod)
DYLD_INTERPOSE(my_mmap, mmap)
static kern_return_t my_Scalar(mach_port_t c, uint32_t sel, const uint64_t *in, uint32_t inCnt, uint64_t *out, uint32_t *outCnt) {
    kern_return_t kr = IOConnectCallScalarMethod(c, sel, in, inCnt, out, outCnt);
    fprintf(stderr, "[trace] Scalar sel %u in %u:[0x%llx 0x%llx 0x%llx] -> kr 0x%x out %u:[0x%llx 0x%llx]\n", sel, inCnt,
            inCnt > 0 ? in[0] : 0, inCnt > 1 ? in[1] : 0, inCnt > 2 ? in[2] : 0, kr, outCnt ? *outCnt : 0,
            (outCnt && *outCnt > 0) ? out[0] : 0, (outCnt && *outCnt > 1) ? out[1] : 0);
    return kr; }
static kern_return_t my_Struct(mach_port_t c, uint32_t sel, const void *in, size_t inS, void *out, size_t *outS) {
    kern_return_t kr = IOConnectCallStructMethod(c, sel, in, inS, out, outS);
    fprintf(stderr, "[trace] Struct sel %u in %zu B -> kr 0x%x out %zu B\n", sel, inS, kr, outS ? *outS : 0);
    return kr; }
DYLD_INTERPOSE(my_Scalar, IOConnectCallScalarMethod)
DYLD_INTERPOSE(my_Struct, IOConnectCallStructMethod)
#include <fcntl.h>
extern int drmIoctl(int fd, unsigned long req, void *arg);
static int my_drmIoctl(int fd, unsigned long req, void *a) {
    int r = drmIoctl(fd, req, a); int e = errno;
    fprintf(stderr, "[trace] drmIoctl fd %d(%s) cmd 0x%lx -> %d errno %d\n", fd, kind(fd), req, r, r ? e : 0);
    errno = e; return r; }
DYLD_INTERPOSE(my_drmIoctl, drmIoctl)
static int my_dup(int fd) { int r = dup(fd); fprintf(stderr, "[trace] dup %d(%s) -> %d\n", fd, kind(fd), r); return r; }
DYLD_INTERPOSE(my_dup, dup)
static int my_fcntl(int fd, int cmd, ...) { va_list ap; va_start(ap, cmd); long a = va_arg(ap, long); va_end(ap);
    int r = fcntl(fd, cmd, a); if (cmd == F_DUPFD || cmd == F_DUPFD_CLOEXEC) fprintf(stderr, "[trace] fcntl dupfd %d(%s) -> %d\n", fd, kind(fd), r); return r; }
DYLD_INTERPOSE(my_fcntl, fcntl)
static int my_close(int fd) { const char *k = kind(fd); int r = close(fd); if (k[0] == 'f') fprintf(stderr, "[trace] close %d(fifo) -> %d\n", fd, r); return r; }
DYLD_INTERPOSE(my_close, close)
