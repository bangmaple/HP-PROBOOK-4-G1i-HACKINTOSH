// vkvenc_probe <libvulkan_intel.dylib>: no GPU work. Instance + physical device only: video extensions, queue
// families and their video ops, and vkGetPhysicalDeviceVideoCapabilitiesKHR for H.264 High, HEVC Main/Main10 and AV1 Main 8/10-bit encode.
#include <vulkan/vulkan.h>
#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
#include <stdlib.h>
#include <time.h>

static double now_ms(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec * 1e3 + t.tv_nsec / 1e6; }

int main(int argc, char **argv) {
	if (argc < 2) { fprintf(stderr, "usage: %s <libvulkan_intel.dylib>\n", argv[0]); return 2; }
	double t0 = now_ms();
	void *h = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
	if (!h) { printf("dlopen: %s\n", dlerror()); return 1; }
	double t1 = now_ms();
	PFN_vkGetInstanceProcAddr gipa = (PFN_vkGetInstanceProcAddr)dlsym(h, "vk_icdGetInstanceProcAddr");
	PFN_vkCreateInstance ci = (PFN_vkCreateInstance)gipa(NULL, "vkCreateInstance");
	VkApplicationInfo app = { VK_STRUCTURE_TYPE_APPLICATION_INFO, NULL, "vkvenc_probe", 1, "none", 1, VK_API_VERSION_1_3 };
	VkInstanceCreateInfo ici = { VK_STRUCTURE_TYPE_INSTANCE_CREATE_INFO, NULL, 0, &app };
	VkInstance inst; VkResult r = ci(&ici, NULL, &inst);
	if (r) { printf("vkCreateInstance %d\n", r); return 1; }
	PFN_vkEnumeratePhysicalDevices epd = (PFN_vkEnumeratePhysicalDevices)gipa(inst, "vkEnumeratePhysicalDevices");
	VkPhysicalDevice pd[4]; uint32_t n = 4;
	r = epd(inst, &n, pd);
	double t2 = now_ms();
	if (r < 0 || !n) { printf("no physical device (%d)\n", r); return 1; }
	PFN_vkGetPhysicalDeviceProperties gp = (PFN_vkGetPhysicalDeviceProperties)gipa(inst, "vkGetPhysicalDeviceProperties");
	VkPhysicalDeviceProperties p; gp(pd[0], &p);
	printf("device: %s 0x%04x api %u.%u.%u driver 0x%x\n", p.deviceName, p.deviceID, VK_API_VERSION_MAJOR(p.apiVersion),
	       VK_API_VERSION_MINOR(p.apiVersion), VK_API_VERSION_PATCH(p.apiVersion), p.driverVersion);
	printf("timing: dlopen %.1f ms, instance+enumerate %.1f ms\n", t1 - t0, t2 - t1);
	PFN_vkEnumerateDeviceExtensionProperties ede = (PFN_vkEnumerateDeviceExtensionProperties)gipa(inst, "vkEnumerateDeviceExtensionProperties");
	static VkExtensionProperties ep[600]; uint32_t ne = 600; ede(pd[0], NULL, &ne, ep);
	int h264e = 0, h265e = 0, av1e = 0;
	for (uint32_t i = 0; i < ne; i++) if (strstr(ep[i].extensionName, "video")) {
		printf("ext: %s\n", ep[i].extensionName);
		if (!strcmp(ep[i].extensionName, "VK_KHR_video_encode_h264")) h264e = 1;
		if (!strcmp(ep[i].extensionName, "VK_KHR_video_encode_h265")) h265e = 1;
		if (!strcmp(ep[i].extensionName, "VK_KHR_video_encode_av1")) av1e = 1;
	}
	PFN_vkGetPhysicalDeviceQueueFamilyProperties2 qfp = (PFN_vkGetPhysicalDeviceQueueFamilyProperties2)gipa(inst, "vkGetPhysicalDeviceQueueFamilyProperties2");
	uint32_t nq = 0; qfp(pd[0], &nq, NULL); if (nq > 16) nq = 16;
	VkQueueFamilyProperties2 qp[16]; VkQueueFamilyVideoPropertiesKHR qv[16];
	for (uint32_t i = 0; i < nq; i++) { qv[i] = (VkQueueFamilyVideoPropertiesKHR){ VK_STRUCTURE_TYPE_QUEUE_FAMILY_VIDEO_PROPERTIES_KHR };
		qp[i] = (VkQueueFamilyProperties2){ VK_STRUCTURE_TYPE_QUEUE_FAMILY_PROPERTIES_2, &qv[i] }; }
	qfp(pd[0], &nq, qp);
	for (uint32_t i = 0; i < nq; i++) printf("queue family %u: flags 0x%x count %u video ops 0x%x\n", i,
		qp[i].queueFamilyProperties.queueFlags, qp[i].queueFamilyProperties.queueCount, qv[i].videoCodecOperations);
	PFN_vkGetPhysicalDeviceVideoCapabilitiesKHR vcap = (PFN_vkGetPhysicalDeviceVideoCapabilitiesKHR)gipa(inst, "vkGetPhysicalDeviceVideoCapabilitiesKHR");
	/* 0 H.264 High, 1 HEVC Main, 2 HEVC Main10, 3 AV1 Main 8-bit, 4 AV1 Main 10-bit */
	static const char *cn[] = { "H.264 High", "HEVC Main", "HEVC Main10", "AV1 Main 8-bit", "AV1 Main 10-bit" };
	for (int c = 0; c < 5 && vcap; c++) {
		VkVideoEncodeH264ProfileInfoKHR p264 = { VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_PROFILE_INFO_KHR, NULL, STD_VIDEO_H264_PROFILE_IDC_HIGH };
		VkVideoEncodeH265ProfileInfoKHR p265 = { VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_PROFILE_INFO_KHR, NULL,
			c == 2 ? STD_VIDEO_H265_PROFILE_IDC_MAIN_10 : STD_VIDEO_H265_PROFILE_IDC_MAIN };
		VkVideoEncodeAV1ProfileInfoKHR pav1 = { VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_PROFILE_INFO_KHR, NULL, STD_VIDEO_AV1_PROFILE_MAIN };
		const int ten = c == 2 || c == 4;
		VkVideoProfileInfoKHR prof = { VK_STRUCTURE_TYPE_VIDEO_PROFILE_INFO_KHR,
			c == 0 ? (void *)&p264 : c <= 2 ? (void *)&p265 : (void *)&pav1,
			c == 0 ? VK_VIDEO_CODEC_OPERATION_ENCODE_H264_BIT_KHR : c <= 2 ? VK_VIDEO_CODEC_OPERATION_ENCODE_H265_BIT_KHR
			       : VK_VIDEO_CODEC_OPERATION_ENCODE_AV1_BIT_KHR,
			VK_VIDEO_CHROMA_SUBSAMPLING_420_BIT_KHR,
			ten ? VK_VIDEO_COMPONENT_BIT_DEPTH_10_BIT_KHR : VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR,
			ten ? VK_VIDEO_COMPONENT_BIT_DEPTH_10_BIT_KHR : VK_VIDEO_COMPONENT_BIT_DEPTH_8_BIT_KHR };
		VkVideoEncodeH264CapabilitiesKHR c264 = { VK_STRUCTURE_TYPE_VIDEO_ENCODE_H264_CAPABILITIES_KHR };
		VkVideoEncodeH265CapabilitiesKHR c265 = { VK_STRUCTURE_TYPE_VIDEO_ENCODE_H265_CAPABILITIES_KHR };
		VkVideoEncodeAV1CapabilitiesKHR cav1 = { VK_STRUCTURE_TYPE_VIDEO_ENCODE_AV1_CAPABILITIES_KHR };
		VkVideoEncodeCapabilitiesKHR ec = { VK_STRUCTURE_TYPE_VIDEO_ENCODE_CAPABILITIES_KHR,
			c == 0 ? (void *)&c264 : c <= 2 ? (void *)&c265 : (void *)&cav1 };
		VkVideoCapabilitiesKHR vc = { VK_STRUCTURE_TYPE_VIDEO_CAPABILITIES_KHR, &ec };
		if (c >= 3 && !av1e) { printf("%s encode caps: no extension\n", cn[c]); continue; }
		r = vcap(pd[0], &prof, &vc);
		printf("%s encode caps: %d", cn[c], r);
		if (!r) printf(" max %ux%u dpb %u refs %u rc 0x%x maxLayers %u quality levels %u", vc.maxCodedExtent.width, vc.maxCodedExtent.height,
			vc.maxDpbSlots, vc.maxActiveReferencePictures, ec.rateControlModes, ec.maxRateControlLayers, ec.maxQualityLevels);
		printf("\n");
	}
	printf("RESULT encode_h264=%d encode_h265=%d encode_av1=%d\n", h264e, h265e, av1e);
	PFN_vkDestroyInstance di = (PFN_vkDestroyInstance)gipa(inst, "vkDestroyInstance"); di(inst, NULL);
	return (h264e && h265e) ? 0 : 3;
}
