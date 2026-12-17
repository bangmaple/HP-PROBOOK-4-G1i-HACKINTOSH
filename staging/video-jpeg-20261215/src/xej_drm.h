// SPDX-License-Identifier: MIT
// xej_drm.h: the smallest i915-uAPI client the JPEG path needs on the XeGfx DRM node (/dev/dri/renderD128 through
// /Library/GPUBundles/xemtl/libdrm.2.dylib, the same route Mesa ANV takes): buffer objects mapped write-combined,
// one context on the first VIDEO (VCS) engine, softpinned 48-bit addresses, execbuffer2 and a bounded wait.
#ifndef XEJ_DRM_H
#define XEJ_DRM_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
	uint32_t handle;
	uint64_t size;
	uint64_t gpu;      // softpinned GPU virtual address in the context's ppGTT
	uint8_t *map;      // CPU mapping (WC)
} XejBo;

typedef struct {
	int fd;
	uint32_t ctx;           // context with engines = { VIDEO:instance }
	uint16_t vcs_instance;
	int vcs_count;
	uint64_t next_gpu;      // bump allocator for softpin addresses
	char why[160];
} XejDev;

int xej_open(XejDev *d);                                    // 0 or -1 (d->why)
void xej_close(XejDev *d);
int xej_bo_new(XejDev *d, XejBo *b, uint64_t size);         // zeroed, mapped, address assigned
void xej_bo_free(XejDev *d, XejBo *b);
// Submits batch (dwords already written into bo batch, `used` bytes) referencing objs[n] (the batch must be in
// objs too, last). Waits up to timeout_ns. 0 done, -1 submit failed, -2 timed out (still running), -3 wait error.
int xej_exec(XejDev *d, XejBo *const *objs, int n, const XejBo *batch, uint32_t used, int64_t timeout_ns);
#endif
