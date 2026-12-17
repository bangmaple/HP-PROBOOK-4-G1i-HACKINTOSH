// SPDX-License-Identifier: MIT
// xej_drm.c: see xej_drm.h.
#include "xej_drm.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include "uapi/drm.h"
#include "uapi/i915_drm.h"

// libdrm (XeGfx build): drmIoctl routes i915 ioctls to the kext; drmNmxMmap maps a GEM mmap offset
extern int drmIoctl(int fd, unsigned long request, void *arg);
extern void *drmNmxMmap(size_t length, int prot, int flags, int fd, long long offset);
extern int drmNmxMunmap(void *addr, size_t length);

#define WHY(...) snprintf(d->why, sizeof d->why, __VA_ARGS__)

int xej_open(XejDev *d)
{
	memset(d, 0, sizeof *d);
	d->fd = open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
	if (d->fd < 0) { WHY("open renderD128: %s", strerror(errno)); return -1; }
	// engines: find the VIDEO class instances
	struct drm_i915_query_item it = { .query_id = DRM_I915_QUERY_ENGINE_INFO };
	struct drm_i915_query q = { .num_items = 1, .items_ptr = (uintptr_t)&it };
	if (drmIoctl(d->fd, DRM_IOCTL_I915_QUERY, &q) || it.length <= 0) { WHY("query engine info: %s / len %d", strerror(errno), it.length); goto fail; }
	struct drm_i915_query_engine_info *ei = calloc(1, it.length);
	it.data_ptr = (uintptr_t)ei;
	if (drmIoctl(d->fd, DRM_IOCTL_I915_QUERY, &q) || it.length <= 0) { free(ei); WHY("query engine info (2): %s", strerror(errno)); goto fail; }
	int found = -1;
	for (uint32_t i = 0; i < ei->num_engines; i++)
		if (ei->engines[i].engine.engine_class == I915_ENGINE_CLASS_VIDEO) { if (found < 0) found = ei->engines[i].engine.engine_instance; d->vcs_count++; }
	free(ei);
	if (found < 0) { WHY("no VIDEO engine (media GT down?)"); goto fail; }
	d->vcs_instance = (uint16_t)found;
	// context whose engine map is { VIDEO:found }
	I915_DEFINE_CONTEXT_PARAM_ENGINES(eng, 1) = { .engines = { { I915_ENGINE_CLASS_VIDEO, d->vcs_instance } } };
	struct drm_i915_gem_context_create_ext_setparam sp = {
		.base = { .name = I915_CONTEXT_CREATE_EXT_SETPARAM },
		.param = { .param = I915_CONTEXT_PARAM_ENGINES, .value = (uintptr_t)&eng, .size = sizeof eng },
	};
	struct drm_i915_gem_context_create_ext cc = { .flags = I915_CONTEXT_CREATE_FLAGS_USE_EXTENSIONS, .extensions = (uintptr_t)&sp };
	if (drmIoctl(d->fd, DRM_IOCTL_I915_GEM_CONTEXT_CREATE_EXT, &cc)) { WHY("context create (VIDEO:%u): %s", d->vcs_instance, strerror(errno)); goto fail; }
	d->ctx = cc.ctx_id;
	d->next_gpu = 0x100000000ull;     // above 4 GiB, below 2^47: canonical, clear of anything the kernel reserves low
	return 0;
fail:
	close(d->fd); d->fd = -1; return -1;
}

void xej_close(XejDev *d)
{
	if (d->fd < 0) return;
	if (d->ctx) { struct drm_i915_gem_context_destroy cd = { .ctx_id = d->ctx }; drmIoctl(d->fd, DRM_IOCTL_I915_GEM_CONTEXT_DESTROY, &cd); }
	close(d->fd); d->fd = -1;
}

int xej_bo_new(XejDev *d, XejBo *b, uint64_t size)
{
	memset(b, 0, sizeof *b);
	size = (size + 0xffff) & ~0xffffull;
	struct drm_i915_gem_create gc = { .size = size };
	if (drmIoctl(d->fd, DRM_IOCTL_I915_GEM_CREATE, &gc)) { WHY("gem create %llu: %s", (unsigned long long)size, strerror(errno)); return -1; }
	b->handle = gc.handle; b->size = gc.size;
	struct drm_i915_gem_mmap_offset mo = { .handle = b->handle, .flags = I915_MMAP_OFFSET_WC };
	if (drmIoctl(d->fd, DRM_IOCTL_I915_GEM_MMAP_OFFSET, &mo)) { WHY("mmap offset: %s", strerror(errno)); goto fail; }
	void *p = drmNmxMmap(b->size, PROT_READ | PROT_WRITE, MAP_SHARED, d->fd, (long long)mo.offset);
	if (p == MAP_FAILED) { WHY("map: %s", strerror(errno)); goto fail; }
	b->map = p;
	memset(b->map, 0, b->size);
	b->gpu = d->next_gpu;
	d->next_gpu += (b->size + 0x1fffff) & ~0x1fffffull;   // 2 MiB granules: no two objects share a page table leaf
	return 0;
fail:
	{ struct drm_gem_close c = { .handle = b->handle }; drmIoctl(d->fd, DRM_IOCTL_GEM_CLOSE, &c); }
	memset(b, 0, sizeof *b); return -1;
}

void xej_bo_free(XejDev *d, XejBo *b)
{
	if (!b->handle) return;
	if (b->map) drmNmxMunmap(b->map, b->size);
	struct drm_gem_close c = { .handle = b->handle }; drmIoctl(d->fd, DRM_IOCTL_GEM_CLOSE, &c);
	memset(b, 0, sizeof *b);
}

int xej_exec(XejDev *d, XejBo *const *objs, int n, const XejBo *batch, uint32_t used, int64_t timeout_ns)
{
	struct drm_i915_gem_exec_object2 eo[16];
	if (n > 16 || n < 1 || objs[n - 1] != batch) { WHY("exec: bad object list"); return -1; }
	memset(eo, 0, sizeof eo);
	for (int i = 0; i < n; i++) {
		eo[i].handle = objs[i]->handle;
		eo[i].offset = objs[i]->gpu;
		eo[i].flags = EXEC_OBJECT_PINNED | EXEC_OBJECT_SUPPORTS_48B_ADDRESS | (objs[i] != batch ? EXEC_OBJECT_WRITE : 0);
	}
	struct drm_i915_gem_execbuffer2 eb = {
		.buffers_ptr = (uintptr_t)eo, .buffer_count = (uint32_t)n,
		.batch_start_offset = 0, .batch_len = (used + 7) & ~7u,
		.flags = 0 /* engine index 0 of the context's map */ | I915_EXEC_NO_RELOC,
		.rsvd1 = d->ctx,
	};
	if (drmIoctl(d->fd, DRM_IOCTL_I915_GEM_EXECBUFFER2, &eb)) { WHY("execbuffer2: %s", strerror(errno)); return -1; }
	struct drm_i915_gem_wait w = { .bo_handle = batch->handle, .timeout_ns = timeout_ns };
	if (drmIoctl(d->fd, DRM_IOCTL_I915_GEM_WAIT, &w)) {
		if (errno == ETIME || errno == ETIMEDOUT) { WHY("wait: timed out"); return -2; }
		WHY("wait: %s", strerror(errno)); return -3;
	}
	return 0;
}
