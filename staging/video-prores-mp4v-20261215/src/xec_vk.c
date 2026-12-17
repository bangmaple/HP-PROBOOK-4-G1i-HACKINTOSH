// SPDX-License-Identifier: MIT
// xec_vk.c: one Vulkan device per process for the ProRes compute decoder (render GT, compute + transfer queues only; no
// video queues). Same recipe as intelxeav1.c's create_device (igmd-videotoolbox, video-system 374d286a): Mesa ANV from
// /Library/GPUBundles/xemtl/libvulkan_intel.dylib (or the copy XeMTL already loaded, same LC_UUID), the optional
// extensions libavutil can use minus host-image-copy and internally-synchronized-queues, the features libavutil enables.
// Created by the first session, shared, destroyed with the last one. After 4 failed GPU frames in a process the device
// is no longer handed out (sessions then decode on the CPU).
#include "xec.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <vulkan/vulkan.h>
#include <libavutil/hwcontext.h>
#include <libavutil/hwcontext_vulkan.h>
#include <libavutil/mem.h>

#ifndef XEC_ANV
#define XEC_ANV "/Library/GPUBundles/xemtl/libvulkan_intel.dylib"
#endif

static struct {
	pthread_mutex_t lock;
	AVBufferRef *dev;
	int users;
	PFN_vkGetInstanceProcAddr gipa;
	VkInstance inst; VkPhysicalDevice pd; VkDevice d;
	VkPhysicalDeviceFeatures2 f; VkPhysicalDeviceVulkan11Features f11; VkPhysicalDeviceVulkan12Features f12;
	VkPhysicalDeviceVulkan13Features f13;
	const char *exts[64]; int nexts;
} G = { .lock = PTHREAD_MUTEX_INITIALIZER };
static _Atomic int g_fails;

static int uuid_of_header(const struct mach_header_64 *mh, uint8_t out[16]) {
	if (!mh || mh->magic != MH_MAGIC_64) return 0;
	const uint8_t *p = (const uint8_t *)(mh + 1);
	for (uint32_t i = 0; i < mh->ncmds; i++) {
		const struct load_command *lc = (const struct load_command *)p;
		if (lc->cmd == LC_UUID) { memcpy(out, ((const struct uuid_command *)lc)->uuid, 16); return 1; }
		p += lc->cmdsize;
	}
	return 0;
}
static int uuid_of_file(const char *path, uint8_t out[16]) {
	uint8_t b[32768];
	const int fd = open(path, O_RDONLY);
	if (fd < 0) return 0;
	const ssize_t n = pread(fd, b, sizeof b, 0);
	close(fd);
	const struct mach_header_64 *mh = (const struct mach_header_64 *)b;
	if (n < (ssize_t)sizeof *mh || mh->magic != MH_MAGIC_64 || sizeof *mh + mh->sizeofcmds > (size_t)n) return 0;
	return uuid_of_header(mh, out);
}
static void *open_anv(const char **path) {
	static const char leaf[] = "/libvulkan_intel.dylib";
	uint8_t want[16], have[16];
	const char *env = getenv("XEC_ANV");                 // tests only (the user's own process)
	if (env) { *path = env; return dlopen(env, RTLD_NOW | RTLD_LOCAL); }
	if (uuid_of_file(XEC_ANV, want))
		for (uint32_t i = 0; i < _dyld_image_count(); i++) {
			const char *n = _dyld_get_image_name(i);
			const size_t l = n ? strlen(n) : 0;
			if (l < sizeof leaf - 1 || strcmp(n + l - (sizeof leaf - 1), leaf)) continue;
			if (!uuid_of_header((const struct mach_header_64 *)_dyld_get_image_header(i), have) || memcmp(have, want, 16)) continue;
			void *h = dlopen(n, RTLD_NOW | RTLD_NOLOAD);
			if (h) { *path = n; return h; }
		}
	*path = XEC_ANV;
	return dlopen(XEC_ANV, RTLD_NOW | RTLD_LOCAL);
}

#define GI(name) PFN_##name name = (PFN_##name)G.gipa(G.inst, #name)
static int create_device(void) {
	const char *anv = XEC_ANV;
	void *h = open_anv(&anv);
	G.gipa = h ? (PFN_vkGetInstanceProcAddr)dlsym(h, "vk_icdGetInstanceProcAddr") : NULL;
	if (!G.gipa) { os_log_error(xec_log(), "xec: %{public}s: no Vulkan driver", anv); return -1; }
	PFN_vkCreateInstance ci = (PFN_vkCreateInstance)G.gipa(NULL, "vkCreateInstance");
	VkApplicationInfo ai = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "xevtcompute", 1, "libavcodec", 0, VK_API_VERSION_1_3 };
	VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, 0, &ai };
	VkResult r = ci ? ci(&ici, NULL, &G.inst) : VK_ERROR_INITIALIZATION_FAILED;
	if (r) { os_log_error(xec_log(), "xec: vkCreateInstance -> %d", r); G.inst = NULL; return -1; }
	GI(vkEnumeratePhysicalDevices); GI(vkEnumerateDeviceExtensionProperties); GI(vkGetPhysicalDeviceFeatures2);
	GI(vkGetPhysicalDeviceQueueFamilyProperties); GI(vkCreateDevice); GI(vkGetPhysicalDeviceProperties);
	uint32_t n = 1;
	r = vkEnumeratePhysicalDevices(G.inst, &n, &G.pd);
	if ((r && r != VK_INCOMPLETE) || !n) { os_log_error(xec_log(), "xec: no physical device (%d)", r); return -1; }

	uint32_t ne = 0; vkEnumerateDeviceExtensionProperties(G.pd, NULL, &ne, NULL);
	VkExtensionProperties *ep = calloc(ne ? ne : 1, sizeof *ep); vkEnumerateDeviceExtensionProperties(G.pd, NULL, &ne, ep);
	int nopt = 0; const char **opt = av_vk_get_optional_device_extensions(&nopt);
	for (int i = 0; i < nopt && G.nexts < 64; i++) {
		if (!strcmp(opt[i], VK_EXT_HOST_IMAGE_COPY_EXTENSION_NAME)) continue;
#ifdef VK_KHR_INTERNALLY_SYNCHRONIZED_QUEUES_EXTENSION_NAME
		if (!strcmp(opt[i], VK_KHR_INTERNALLY_SYNCHRONIZED_QUEUES_EXTENSION_NAME)) continue;
#endif
		if (!strncmp(opt[i], "VK_KHR_video", 12)) continue;   // compute only: no video queues, no video extensions
		for (uint32_t j = 0; j < ne; j++) if (!strcmp(opt[i], ep[j].extensionName)) { G.exts[G.nexts++] = opt[i]; break; }
	}
	av_free(opt);
	free(ep);

	VkPhysicalDeviceVulkan13Features s13 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES };
	VkPhysicalDeviceVulkan12Features s12 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &s13 };
	VkPhysicalDeviceVulkan11Features s11 = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, &s12 };
	VkPhysicalDeviceFeatures2 s = { VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &s11 };
	vkGetPhysicalDeviceFeatures2(G.pd, &s);
	G.f13 = (VkPhysicalDeviceVulkan13Features){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_3_FEATURES };
	G.f12 = (VkPhysicalDeviceVulkan12Features){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_2_FEATURES, &G.f13 };
	G.f11 = (VkPhysicalDeviceVulkan11Features){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_VULKAN_1_1_FEATURES, &G.f12 };
	G.f = (VkPhysicalDeviceFeatures2){ VK_STRUCTURE_TYPE_PHYSICAL_DEVICE_FEATURES_2, &G.f11 };
#define C(dst, src, x) dst.x = src.x
	C(G.f, s, features.shaderImageGatherExtended); C(G.f, s, features.shaderStorageImageReadWithoutFormat);
	C(G.f, s, features.shaderStorageImageWriteWithoutFormat); C(G.f, s, features.fragmentStoresAndAtomics);
	C(G.f, s, features.vertexPipelineStoresAndAtomics); C(G.f, s, features.shaderInt64); C(G.f, s, features.shaderInt16);
	C(G.f11, s11, samplerYcbcrConversion); C(G.f11, s11, storagePushConstant16); C(G.f11, s11, storageBuffer16BitAccess);
	C(G.f11, s11, uniformAndStorageBuffer16BitAccess);
	C(G.f12, s12, timelineSemaphore); C(G.f12, s12, scalarBlockLayout); C(G.f12, s12, bufferDeviceAddress);
	C(G.f12, s12, hostQueryReset); C(G.f12, s12, storagePushConstant8); C(G.f12, s12, shaderInt8);
	C(G.f12, s12, storageBuffer8BitAccess); C(G.f12, s12, uniformAndStorageBuffer8BitAccess); C(G.f12, s12, shaderFloat16);
	C(G.f12, s12, vulkanMemoryModel); C(G.f12, s12, vulkanMemoryModelDeviceScope); C(G.f12, s12, uniformBufferStandardLayout);
	C(G.f12, s12, runtimeDescriptorArray); C(G.f12, s12, shaderSubgroupExtendedTypes);
	C(G.f13, s13, dynamicRendering); C(G.f13, s13, maintenance4); C(G.f13, s13, synchronization2);
	C(G.f13, s13, computeFullSubgroups); C(G.f13, s13, subgroupSizeControl); C(G.f13, s13, shaderZeroInitializeWorkgroupMemory);
#undef C
	if (!G.f12.timelineSemaphore || !G.f13.synchronization2) { os_log_error(xec_log(), "xec: no timeline semaphores or synchronization2"); return -1; }

	uint32_t nq = 0; vkGetPhysicalDeviceQueueFamilyProperties(G.pd, &nq, NULL);
	if (nq > 16) nq = 16;
	VkQueueFamilyProperties qp[16];
	vkGetPhysicalDeviceQueueFamilyProperties(G.pd, &nq, qp);
	static const float prio[2] = { 1, 1 };
	VkDeviceQueueCreateInfo qci[16]; uint32_t nqci = 0;
	AVBufferRef *ref = av_hwdevice_ctx_alloc(AV_HWDEVICE_TYPE_VULKAN);
	if (!ref) return -1;
	AVVulkanDeviceContext *hw = ((AVHWDeviceContext *)ref->data)->hwctx;
	int have_compute = 0;
	for (uint32_t i = 0; i < nq; i++) {
		const VkQueueFlags fl = qp[i].queueFlags;
		if (fl & (VK_QUEUE_VIDEO_DECODE_BIT_KHR | VK_QUEUE_VIDEO_ENCODE_BIT_KHR)) continue;
		VkQueueFlags use = fl & (VK_QUEUE_GRAPHICS_BIT | VK_QUEUE_COMPUTE_BIT | VK_QUEUE_TRANSFER_BIT);
		if (!use) continue;
		uint32_t cnt = (fl & VK_QUEUE_COMPUTE_BIT) ? 2 : 1;
		if (cnt > qp[i].queueCount) cnt = qp[i].queueCount;
		qci[nqci++] = (VkDeviceQueueCreateInfo){ VK_STRUCTURE_TYPE_DEVICE_QUEUE_CREATE_INFO, NULL, 0, i, cnt, prio };
		hw->qf[hw->nb_qf++] = (AVVulkanDeviceQueueFamily){ (int)i, (int)cnt, use, 0 };
		have_compute |= !!(fl & VK_QUEUE_COMPUTE_BIT);
	}
	if (!have_compute) { os_log_error(xec_log(), "xec: no compute queue"); av_buffer_unref(&ref); return -1; }
	VkDeviceCreateInfo dci = { VK_STRUCTURE_TYPE_DEVICE_CREATE_INFO, &G.f, 0, nqci, qci, 0, NULL, (uint32_t)G.nexts, G.exts, NULL };
	r = vkCreateDevice(G.pd, &dci, NULL, &G.d);
	if (r) { os_log_error(xec_log(), "xec: vkCreateDevice -> %d", r); G.d = NULL; av_buffer_unref(&ref); return -1; }
	VkPhysicalDeviceProperties pp; vkGetPhysicalDeviceProperties(G.pd, &pp);
	hw->get_proc_addr = G.gipa; hw->inst = G.inst; hw->phys_dev = G.pd; hw->act_dev = G.d;
	hw->device_features = G.f;
	hw->enabled_dev_extensions = G.exts; hw->nb_enabled_dev_extensions = G.nexts;
	int err = av_hwdevice_ctx_init(ref);
	if (err < 0) { os_log_error(xec_log(), "xec: av_hwdevice_ctx_init -> %d", err); av_buffer_unref(&ref); return -1; }
	G.dev = ref;
	os_log(xec_log(), "xec: Vulkan compute device in pid %d: %{public}s (%{public}s), %d extensions", getpid(), pp.deviceName, anv, G.nexts);
	return 0;
}

static void destroy_locked(void) {
	if (G.dev) av_buffer_unref(&G.dev);   // libavutil's context only; the device and instance are ours
	if (G.d) { ((PFN_vkDeviceWaitIdle)G.gipa(G.inst, "vkDeviceWaitIdle"))(G.d); ((PFN_vkDestroyDevice)G.gipa(G.inst, "vkDestroyDevice"))(G.d, NULL); }
	if (G.inst) ((PFN_vkDestroyInstance)G.gipa(G.inst, "vkDestroyInstance"))(G.inst, NULL);
	G.inst = NULL; G.d = NULL; G.pd = NULL; G.nexts = 0;
}

AVBufferRef *xec_vk_get(void) {
	// CPU instead of the GPU: per process XEPRORES_CPU=1, system-wide the root-owned flag enable-vt-prores-cpu (on this
	// machine libavcodec's CPU ProRes decoder is faster than the compute path, see README)
	if (getenv("XEPRORES_CPU") || xec_flag_ok(XEC_FLAG_PRCPU) || atomic_load(&g_fails) >= 4) return NULL;
	pthread_mutex_lock(&G.lock);
	if (!G.dev) {
		static int attempts;
		if (attempts++ < 2) {
			xec_av_log_init();
			if (create_device() < 0) destroy_locked();
		}
	}
	AVBufferRef *r = G.dev ? av_buffer_ref(G.dev) : NULL;
	if (r) G.users++;
	pthread_mutex_unlock(&G.lock);
	return r;
}

void xec_vk_put(void) {
	pthread_mutex_lock(&G.lock);
	if (G.users && !--G.users && G.dev) {
		destroy_locked();
		os_log(xec_log(), "xec: last ProRes GPU session gone in pid %d - Vulkan device destroyed", getpid());
	}
	pthread_mutex_unlock(&G.lock);
}

void xec_vk_failed(void) {
	int n = atomic_fetch_add(&g_fails, 1) + 1;
	g_xec_stats.gpu_fails = n;
	if (n == 4) os_log_error(xec_log(), "xec: 4 GPU frame failures in pid %d - ProRes GPU path off for this process", getpid());
}
