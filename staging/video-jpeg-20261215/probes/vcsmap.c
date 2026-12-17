// SPDX-License-Identifier: MIT
// vcsmap: does a VCS write land where the CPU WC mapping expects it? MI_STORE_DWORD_IMM at many offsets.
#include <stdio.h>
#include <string.h>
#include "../src/xej_drm.h"
int main(void)
{
	XejDev d; if (xej_open(&d)) { printf("open: %s\n", d.why); return 1; }
	XejBo dst, bb; if (xej_bo_new(&d, &dst, 65536) || xej_bo_new(&d, &bb, 65536)) { printf("bo\n"); return 1; }
	uint32_t *b = (uint32_t *)bb.map, k = 0, offs[512], n = 0;
	for (uint32_t o = 0; o < 65536; o += (o < 1024 ? 16 : 1020)) offs[n++] = o & ~3u;
	for (uint32_t i = 0; i < n; i++) { uint64_t a = dst.gpu + offs[i]; b[k++] = (0x20u << 23) | 2; b[k++] = (uint32_t)a; b[k++] = (uint32_t)(a >> 32); b[k++] = 0xA0000000u | offs[i]; }
	b[k++] = 0x13000003; b[k++] = 0; b[k++] = 0; b[k++] = 0; b[k++] = 0;
	b[k++] = 0x05000000; if (k & 1) b[k++] = 0;
	XejBo *objs[] = { &dst, &bb };
	int r = xej_exec(&d, objs, 2, &bb, k * 4, 2000000000ll);
	int bad = 0, nz = 0;
	for (uint32_t i = 0; i < n; i++) if (((uint32_t *)dst.map)[offs[i] / 4] != (0xA0000000u | offs[i])) { if (bad < 5) printf("offset %u: got %08x\n", offs[i], ((uint32_t *)dst.map)[offs[i] / 4]); bad++; }
	for (uint32_t i = 0; i < 65536 / 4; i++) nz += ((uint32_t *)dst.map)[i] != 0;
	printf("exec %d, %u stores, %d misplaced, %d nonzero dwords in buffer\n", r, n, bad, nz);
	return bad != 0;
}
