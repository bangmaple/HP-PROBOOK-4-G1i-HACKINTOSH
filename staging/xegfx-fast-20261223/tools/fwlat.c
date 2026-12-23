/* fwlat: is the submit wait the GT wake-up? I915_REG_READ of the render timestamp only takes a forcewake.
 * Modes per gap: A submit alone; B REG_READ then submit; C another thread starts REG_READ, submit follows lead_us later. */
/* from eblat: submit latency of a no-op batch as a function of how long the GPU was idle before. Very light: one 24-byte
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

#include <pthread.h>
#include <stdatomic.h>
static double regrd(void) { struct drm_i915_reg_read r = { .offset = 0x2358 | I915_REG_READ_8B_WA }; double a = us(); if (io(DRM_IOCTL_I915_REG_READ, &r)) { perror("reg_read"); exit(1); } return us() - a; }
static atomic_int go, quit;
static void *kick(void *x) { for (;;) { while (!atomic_load(&go)) { if (atomic_load(&quit)) return 0; } atomic_store(&go, 0); regrd(); } }
static double med(double *v, int n) { qsort(v, n, 8, cmp); return v[n / 2]; }
int main(int argc, char **argv) {
	int n = 30, gap = argc > 1 ? atoi(argv[1]) : 15000;
	struct drm_i915_gem_context_create cc = { 0 };
	struct drm_i915_gem_exec_object2 o[2] = { 0 };
	struct drm_i915_gem_execbuffer2 eb = { 0 };
	double s[30], d[30], r[30];
	fd = open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
	if (fd < 0 || io(DRM_IOCTL_I915_GEM_CONTEXT_CREATE, &cc)) { perror("open/context"); return 1; }
	uint32_t hb = bo(4096), ht = bo(4096);
	volatile uint32_t *b = map(hb, 4096), *t = map(ht, 4096);
	if (!b || !t) { perror("map"); return 1; }
	b[0] = (0x20u << 23) | 2; b[1] = 0x200000; b[2] = 0; b[3] = 1; b[4] = 0x0au << 23; b[5] = 0;
	o[0].handle = ht; o[0].offset = 0x200000; o[0].flags = EXEC_OBJECT_PINNED | EXEC_OBJECT_SUPPORTS_48B_ADDRESS | EXEC_OBJECT_WRITE;
	o[1].handle = hb; o[1].offset = 0x100000; o[1].flags = EXEC_OBJECT_PINNED | EXEC_OBJECT_SUPPORTS_48B_ADDRESS;
	eb.buffers_ptr = (uintptr_t)o; eb.buffer_count = 2; eb.batch_len = 24; eb.flags = I915_EXEC_RENDER | I915_EXEC_NO_RELOC; eb.rsvd1 = cc.ctx_id;
	static const int leads[] = { -2, -1, 100, 300, 600, 1000 };
	printf("%-22s %8s %8s %8s\n", "mode (p50 us)", "regread", "submit", "done");
	for (unsigned m = 0; m < 6; m++) {
		pthread_t th; atomic_store(&quit, 0);
		for (int i = 0; i < n; i++) {
			struct drm_i915_gem_wait w = { .bo_handle = hb, .timeout_ns = 1000000000ll };
			r[i] = 0;
			if (leads[m] > 0 && i == 0) ;
			usleep(gap);
			if (leads[m] == -1) r[i] = regrd();
			if (leads[m] > 0) {
				atomic_store(&quit, 0); pthread_create(&th, 0, kick, 0); usleep(gap);
				atomic_store(&go, 1); for (double e = us() + leads[m]; us() < e; ) ;
			}
			double a = us();
			if (io(DRM_IOCTL_I915_GEM_EXECBUFFER2, &eb)) { perror("execbuffer"); return 1; }
			double c = us();
			if (io(DRM_IOCTL_I915_GEM_WAIT, &w)) { perror("wait"); return 1; }
			double e = us();
			s[i] = c - a; d[i] = e - a;
			if (leads[m] > 0) { atomic_store(&quit, 1); pthread_join(th, 0); }
		}
		char nm[40]; snprintf(nm, sizeof nm, leads[m] == -2 ? "A submit alone" : leads[m] == -1 ? "B regread, submit" : "C kick %d us before", leads[m]);
		printf("%-22s %8.0f %8.0f %8.0f\n", nm, med(r, n), med(s, n), med(d, n));
	}
	return 0;
}
