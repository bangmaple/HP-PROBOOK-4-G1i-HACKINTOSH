/* eblat: submit latency of a no-op batch as a function of how long the GPU was idle before. Very light: one 24-byte
 * batch (one MI_STORE_DWORD_IMM) per sample. usage: eblat [samples] [render|copy] */
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <mach/mach_time.h>
#include <unistd.h>
#include <drm.h>
#include <i915_drm.h>
struct xg_drm_mmap { uint64_t offset, size; uint32_t prot, flags; uint64_t addr; };
#define XG_DRM_IOCTL_MMAP _IOWR('N', 0x40, struct xg_drm_mmap)
static int fd;
static int io(unsigned long c, void *a) { int r; do r = ioctl(fd, c, a); while (r == -1 && (errno == EINTR || errno == EAGAIN)); return r; }
static double us(void) { static mach_timebase_info_data_t t; if (!t.denom) mach_timebase_info(&t); return (double)mach_absolute_time() * t.numer / t.denom / 1000.0; }
static int cmp(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return x < y ? -1 : x > y; }
static uint32_t bo(uint64_t s) { struct drm_i915_gem_create c = { .size = s }; return io(DRM_IOCTL_I915_GEM_CREATE, &c) ? 0 : c.handle; }
static void *map(uint32_t h, uint64_t s) {
	struct drm_i915_gem_mmap_offset mo = { .handle = h, .flags = I915_MMAP_OFFSET_WC };
	struct xg_drm_mmap m = { .size = s, .prot = 3 };
	if (io(DRM_IOCTL_I915_GEM_MMAP_OFFSET, &mo)) return 0;
	m.offset = mo.offset;
	return io(XG_DRM_IOCTL_MMAP, &m) ? 0 : (void *)(uintptr_t)m.addr;
}
int main(int argc, char **argv) {
	int n = argc > 1 ? atoi(argv[1]) : 40;
	uint64_t ring = argc > 2 && !strcmp(argv[2], "copy") ? I915_EXEC_BLT : I915_EXEC_RENDER;
	static const int gaps[] = { 0, 50, 200, 500, 1000, 2000, 5000, 10000, 20000 };
	struct drm_i915_gem_context_create cc = { 0 };
	struct drm_i915_gem_exec_object2 o[2] = { 0 };
	struct drm_i915_gem_execbuffer2 eb = { 0 };
	double *s, *d;
	if (n > 100) n = 100;
	s = calloc(n, 8); d = calloc(n, 8);
	fd = open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
	if (fd < 0 || io(DRM_IOCTL_I915_GEM_CONTEXT_CREATE, &cc)) { perror("open/context"); return 1; }
	uint32_t hb = bo(4096), ht = bo(4096);
	volatile uint32_t *b = map(hb, 4096), *t = map(ht, 4096);
	if (!b || !t) { perror("map"); return 1; }
	b[0] = (0x20u << 23) | 2; b[1] = 0x200000; b[2] = 0; b[3] = 1; b[4] = 0x0au << 23; b[5] = 0;
	o[0].handle = ht; o[0].offset = 0x200000; o[0].flags = EXEC_OBJECT_PINNED | EXEC_OBJECT_SUPPORTS_48B_ADDRESS | EXEC_OBJECT_WRITE;
	o[1].handle = hb; o[1].offset = 0x100000; o[1].flags = EXEC_OBJECT_PINNED | EXEC_OBJECT_SUPPORTS_48B_ADDRESS;
	eb.buffers_ptr = (uintptr_t)o; eb.buffer_count = 2; eb.batch_len = 24; eb.flags = ring | I915_EXEC_NO_RELOC; eb.rsvd1 = cc.ctx_id;
	printf("%8s %10s %10s %10s | %10s %10s\n", "gap_us", "submit_p10", "submit_p50", "submit_p90", "done_p50", "done_p90");
	for (unsigned g = 0; g < sizeof(gaps) / sizeof(gaps[0]); g++) {
		for (int i = -3; i < n; i++) {
			struct drm_i915_gem_wait w = { .bo_handle = hb, .timeout_ns = 1000000000ll };
			if (gaps[g] >= 1000) usleep(gaps[g]);
			else for (double e = us() + gaps[g]; us() < e; ) ;
			double a = us();
			if (io(DRM_IOCTL_I915_GEM_EXECBUFFER2, &eb)) { perror("execbuffer"); return 1; }
			double c = us();
			if (io(DRM_IOCTL_I915_GEM_WAIT, &w)) { perror("wait"); return 1; }
			double e = us();
			if (i >= 0) { s[i] = c - a; d[i] = e - a; }
		}
		qsort(s, n, 8, cmp); qsort(d, n, 8, cmp);
		printf("%8d %10.0f %10.0f %10.0f | %10.0f %10.0f\n", gaps[g], s[n / 10], s[n / 2], s[n * 9 / 10], d[n / 2], d[n * 9 / 10]);
	}
	return 0;
}
