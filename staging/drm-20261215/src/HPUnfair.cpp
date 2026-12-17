//
//  HPUnfair.cpp
//
//  Standalone port of WhateverGreen's "unfair" module (kern_unfair.cpp, Copyright (c) 2021 vit9696,
//  BSD-3-Clause, see upstream-weg/LICENSE.txt; pinned to WhateverGreen commit in upstream-weg/COMMIT).
//
//  Why a separate kext: WhateverGreen 1.7.2 is in EFI/OC/Kexts but disabled on this machine. Enabling it
//  would also rename the Arc 140T IOPCIDevice (GFX0 -> IGPU) and the HECI device (-> IMEI), run its igfx
//  module against an unknown Arrow Lake device-id and copy the boot console into the first IOFramebuffer
//  (gfxrst), none of which the XeGfx stack was tested with (XeGfxIntelFB/XeGfxFBClaim match IONameMatch
//  "display"). This kext contains ONLY the three userspace page patches of the unfair module and nothing
//  else: no device renames, no IOKit property edits except the optional hwgva-id (bit 4), no framebuffer hooks.
//
//  Behaviour is identical to WhateverGreen unfairgva, but the bitmask is read from its own boot-arg
//  `hpunfair=<mask>` (so it can never double-apply with WhateverGreen's `unfairgva`):
//     1 = CoreLSKD/CoreLSKDMSE: `mov eax,1; cpuid` -> `mov eax,0x306C3` (report a Haswell CPUID signature
//         to the FairPlay streaming key code; this CPU reports 0xC0652 = Arrow Lake, unknown to Apple)
//     2 = dyld shared cache (VideoToolbox): "MacPro5,1\0MacPro6,1\0" model list -> this Mac's model
//         (WhateverGreen calls it "relax HDCP requirements")
//     4 = dyld shared cache (AppleGVA): read `hwgva-id` (= iMacPro1,1 board-id) instead of `board-id`
//  hpunfair=0 or absent: the kext loads and does nothing (no route is installed).
//  -hpunfairoff: Lilu does not start the plugin at all.
//
//  Status (no root needed): sysctl debug.hpunfair.status
//

#include <Headers/plugin_start.hpp>
#include <Headers/kern_api.hpp>
#include <Headers/kern_devinfo.hpp>
#include <Headers/kern_patcher.hpp>
#include <Headers/kern_user.hpp>
#include <Headers/kern_util.hpp>
#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IODeviceTreeSupport.h>
#include <sys/sysctl.h>
#include <sys/vnode.h>

namespace {

enum : uint32_t {
	UnfairAllowHardwareDrmStreamDecoderOnOldCpuid = 1,
	UnfairRelaxHdcpRequirements = 2,
	UnfairCustomAppleGvaBoardId = 4,
	UnfairDyldSharedCache = UnfairRelaxHdcpRequirements | UnfairCustomAppleGvaBoardId,
	UnfairAllBits = 7,
};

uint32_t gMask {0};
uint32_t gRouted {0};
volatile int32_t gHitsCpuid {0};
volatile int32_t gHitsHdcp {0};
volatile int32_t gHitsBoardId {0};
mach_vm_address_t orgCsValidatePage {0};

void csValidatePage(vnode *vp, memory_object_t pager, memory_object_offset_t page_offset, const void *data,
                    int *validated_p, int *tainted_p, int *nx_p) {
	FunctionCast(csValidatePage, orgCsValidatePage)(vp, pager, page_offset, data, validated_p, tainted_p, nx_p);

	const uint32_t mask = gMask;
	if (mask == 0 || data == nullptr)
		return;

	char path[PATH_MAX];
	int pathlen = PATH_MAX;
	if (vn_getpath(vp, path, &pathlen) != 0)
		return;

	if ((mask & UnfairDyldSharedCache) != 0 && UserPatcher::matchSharedCachePath(path)) {
		if ((mask & UnfairRelaxHdcpRequirements) != 0) {
			static const uint8_t find[29] = {
				0x4D, 0x61, 0x63, 0x50, 0x72, 0x6F, 0x35, 0x2C, 0x31, 0x00, 0x4D, 0x61, 0x63, 0x50, 0x72, 0x6F,
				0x36, 0x2C, 0x31, 0x00, 0x49, 0x4F, 0x53, 0x65, 0x72, 0x76, 0x69, 0x63, 0x65
			};
			if (UNLIKELY(KernelPatcher::findAndReplace(const_cast<void *>(data), PAGE_SIZE, find, sizeof(find),
			                                           BaseDeviceInfo::get().modelIdentifier, 20))) {
				__atomic_fetch_add(&gHitsHdcp, 1, __ATOMIC_RELAXED);
				DBGLOG("hpunfair", "patched relaxed drm model");
			}
		}

		if ((mask & UnfairCustomAppleGvaBoardId) != 0) {
			static const uint8_t find[18] = {
				0x62, 0x6F, 0x61, 0x72, 0x64, 0x2D, 0x69, 0x64, 0x00, 0x68, 0x77, 0x2E, 0x6D, 0x6F, 0x64, 0x65,
				0x6C
			};
			static const uint8_t repl[5] = {0x68, 0x77, 0x67, 0x76, 0x61};
			if (UNLIKELY(KernelPatcher::findAndReplace(const_cast<void *>(data), PAGE_SIZE, find, sizeof(find),
			                                           repl, sizeof(repl)))) {
				__atomic_fetch_add(&gHitsBoardId, 1, __ATOMIC_RELAXED);
				DBGLOG("hpunfair", "patched board-id -> hwgva-id");
			}
		}
	} else if ((mask & UnfairAllowHardwareDrmStreamDecoderOnOldCpuid) != 0 &&
	           (UNLIKELY(strcmp(path, "/System/Library/PrivateFrameworks/CoreLSKDMSE.framework/Versions/A/CoreLSKDMSE") == 0) ||
	            UNLIKELY(strcmp(path, "/System/Library/PrivateFrameworks/CoreLSKD.framework/Versions/A/CoreLSKD") == 0))) {
		static const uint8_t find[] = {0xC7, 0xC0, 0x01, 0x00, 0x00, 0x00, 0x0F, 0xA2};
		static const uint8_t repl[] = {0xC7, 0xC0, 0xC3, 0x06, 0x03, 0x00, 0x90, 0x90};
		if (UNLIKELY(KernelPatcher::findAndReplace(const_cast<void *>(data), PAGE_SIZE, find, sizeof(find),
		                                           repl, sizeof(repl)))) {
			__atomic_fetch_add(&gHitsCpuid, 1, __ATOMIC_RELAXED);
			DBGLOG("hpunfair", "patched streaming cpuid to haswell");
		}
	}
}

// Read-only status. Plain snprintf of a few integers: no locks, no cross-calls.
int sysctlStatus(struct sysctl_oid *, void *, int, struct sysctl_req *req) {
	char buf[192];
	snprintf(buf, sizeof(buf), "version=%s mask=%u routed=%u model=%s hits_cpuid=%d hits_hdcp=%d hits_boardid=%d",
	         xStringify(MODULE_VERSION), gMask, gRouted, BaseDeviceInfo::get().modelIdentifier,
	         static_cast<int>(__atomic_load_n(&gHitsCpuid, __ATOMIC_RELAXED)), static_cast<int>(__atomic_load_n(&gHitsHdcp, __ATOMIC_RELAXED)), static_cast<int>(__atomic_load_n(&gHitsBoardId, __ATOMIC_RELAXED)));
	return SYSCTL_OUT(req, buf, strlen(buf) + 1);
}

SYSCTL_NODE(_debug, OID_AUTO, hpunfair, CTLFLAG_RD | CTLFLAG_LOCKED, 0, "HPUnfair (WhateverGreen unfairgva port)");
SYSCTL_PROC(_debug_hpunfair, OID_AUTO, status, CTLTYPE_STRING | CTLFLAG_RD | CTLFLAG_LOCKED, 0, 0,
            sysctlStatus, "A", "mask, route state and patch hit counters");

bool gSysctlRegistered = false;

void onPatcherLoad(void *, KernelPatcher &patcher) {
	if (!gSysctlRegistered) {
		sysctl_register_oid(&sysctl__debug_hpunfair);
		sysctl_register_oid(&sysctl__debug_hpunfair_status);
		gSysctlRegistered = true;
	}

	if (gMask == 0) {
		SYSLOG("hpunfair", "hpunfair boot-arg absent or 0, staying inert");
		return;
	}

	if ((gMask & UnfairCustomAppleGvaBoardId) != 0) {
		auto entry = IORegistryEntry::fromPath("/", gIODTPlane);
		if (entry) {
			entry->setProperty("hwgva-id", const_cast<char *>("Mac-7BA5B2D9E42DDD94"),
			                   static_cast<uint32_t>(sizeof("Mac-7BA5B2D9E42DDD94")));
			entry->release();
		} else {
			SYSLOG("hpunfair", "failed to obtain iodt tree, dropping bit 4");
			gMask &= ~static_cast<uint32_t>(UnfairCustomAppleGvaBoardId);
		}
	}

	KernelPatcher::RouteRequest csRoute("_cs_validate_page", csValidatePage, orgCsValidatePage);
	if (patcher.routeMultipleLong(KernelPatcher::KernelID, &csRoute, 1)) {
		gRouted = 1;
		SYSLOG("hpunfair", "active, mask %u (model %s)", gMask, BaseDeviceInfo::get().modelIdentifier);
	} else {
		SYSLOG("hpunfair", "failed to route _cs_validate_page (err %d), inert", static_cast<int>(patcher.getError()));
		patcher.clearError();
		gMask = 0;
	}
}

void pluginStart() {
	uint32_t v = 0;
	if (PE_parse_boot_argn("hpunfair", &v, sizeof(v)))
		gMask = v & UnfairAllBits;
	SYSLOG("hpunfair", "%s start, hpunfair=%u", xStringify(MODULE_VERSION), gMask);
	lilu.onPatcherLoadForce(onPatcherLoad);
}

const char *bootargOff[]   = {"-hpunfairoff"};
const char *bootargDebug[] = {"-hpunfairdbg"};
const char *bootargBeta[]  = {"-hpunfairbeta"};

} // namespace

PluginConfiguration ADDPR(config) {
	xStringify(PRODUCT_NAME),
	parseModuleVersion(xStringify(MODULE_VERSION)),
	LiluAPI::AllowNormal,
	bootargOff,
	arrsize(bootargOff),
	bootargDebug,
	arrsize(bootargDebug),
	bootargBeta,
	arrsize(bootargBeta),
	KernelVersion::BigSur,
	KernelVersion::Tahoe,
	pluginStart
};
