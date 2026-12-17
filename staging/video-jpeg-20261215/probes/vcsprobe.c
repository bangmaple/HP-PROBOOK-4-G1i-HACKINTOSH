// SPDX-License-Identifier: MIT
// vcsprobe: phase 1 of the JPEG path. Proves a non-ANV client can submit to the media GT's video (VCS) engine
// through the XeGfx i915 uAPI: one MI_STORE_DWORD_IMM into a second buffer, then MI_BATCH_BUFFER_END.
// Harmless batch: no MFX state is touched.
#include <stdio.h>
#include <string.h>
#include <mach/mach_time.h>
#include "../src/xej_drm.h"

int main(void)
{
	XejDev d;
	if (xej_open(&d)) { printf("open: %s\n", d.why); return 1; }
	printf("VIDEO engines: %d, using instance %u, ctx %u\n", d.vcs_count, d.vcs_instance, d.ctx);
	XejBo dst, bb;
	if (xej_bo_new(&d, &dst, 4096) || xej_bo_new(&d, &bb, 4096)) { printf("bo: %s\n", d.why); return 1; }
	int ok = 0;
	for (int round = 0; round < 3; round++) {
		uint32_t *b = (uint32_t *)bb.map, v = 0xC0DE0000u | round, k = 0;
		((volatile uint32_t *)dst.map)[4] = 0;
		b[k++] = (0x20u << 23) | 2;                 // MI_STORE_DWORD_IMM, 64-bit address, ppGTT
		b[k++] = (uint32_t)(dst.gpu + 16);
		b[k++] = (uint32_t)((dst.gpu + 16) >> 32);
		b[k++] = v;
		b[k++] = 0x05000000u;                        // MI_BATCH_BUFFER_END
		b[k++] = 0;
		XejBo *objs[] = { &dst, &bb };
		uint64_t t0 = mach_absolute_time();
		int r = xej_exec(&d, objs, 2, &bb, k * 4, 2000000000ll);
		uint64_t t1 = mach_absolute_time();
		mach_timebase_info_data_t tb; mach_timebase_info(&tb);
		uint32_t got = ((volatile uint32_t *)dst.map)[4];
		printf("round %d: exec %d (%s) value %08x %s, %.1f us\n", round, r, r ? d.why : "ok", got, got == v ? "MATCH" : "MISMATCH",
		       (double)(t1 - t0) * tb.numer / tb.denom / 1000.0);
		ok += (r == 0 && got == v);
	}
	xej_bo_free(&d, &dst); xej_bo_free(&d, &bb); xej_close(&d);
	printf("%s\n", ok == 3 ? "VCS SUBMIT OK" : "VCS SUBMIT FAILED");
	return ok == 3 ? 0 : 2;
}
