// m2test: raw MFX MPEG-2 decode of m2enc streams against their exact expected pictures (no VideoToolbox).
// GPU WORK: run only after the idr-fixed XeGfx core is installed (tests/run-after-fixed-core.sh).
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include "../src/xem2_mpeg2.h"
static XejDev dev; static Xem2Ctx ctx; static int nframes, bad, W, H; static uint8_t *expect, *got;
static int cb(void *c, const Xem2Pic *p, const uint8_t *d, size_t n)
{
	char why[160]; int done = 0, idx = -1;
	struct timespec t0, t1; clock_gettime(CLOCK_MONOTONIC, &t0);
	int r = xem2_decode_picture(&dev, &ctx, p, d, n, 500000000ll, &done, &idx, why, sizeof why);
	clock_gettime(CLOCK_MONOTONIC, &t1);
	printf("  picture type %d struct %d: %s%s (%.2f ms)\n", p->type, p->picture_structure, r ? "FAILED: " : "ok", r ? why : "",
	       (t1.tv_sec - t0.tv_sec) * 1e3 + (t1.tv_nsec - t0.tv_nsec) / 1e6);
	if (r) { bad++; return -1; }
	if (!done) return 0;
	xem2_detile_nv12(&ctx, idx, got, (size_t)W, got + (size_t)W * H, (size_t)W, W, H);
	const uint8_t *e = expect + (size_t)nframes * W * H * 3 / 2;
	int maxd = 0; long nd = 0;
	for (size_t i = 0; i < (size_t)W * H * 3 / 2; i++) { int dd = abs(got[i] - e[i]); if (dd) nd++; if (dd > maxd) maxd = dd; }
	printf("  frame %d: %ld of %d bytes differ, max diff %d -> %s\n", nframes, nd, W * H * 3 / 2, maxd, maxd <= 1 ? "MATCH" : "MISMATCH");
	if (maxd > 1) { bad++;
		printf("    Y row 0 got:"); for (int x = 0; x < 16 && x < W; x++) printf(" %3d", got[x]); printf("\n    Y row 0 exp:"); for (int x = 0; x < 16 && x < W; x++) printf(" %3d", e[x]); printf("\n"); }
	nframes++;
	return 0;
}
int main(int argc, char **argv)
{
	if (argc < 2) { fprintf(stderr, "usage: m2test stream.m2v ...\n"); return 1; }
	if (xej_open(&dev)) { printf("device: %s\n", dev.why); return 2; }
	xem2_reset_refs(&ctx);
	for (int a = 1; a < argc; a++) {
		char p[1024]; FILE *f = fopen(argv[a], "rb");
		fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
		uint8_t *buf = malloc((size_t)sz); fread(buf, 1, (size_t)sz, f); fclose(f);
		W = (buf[4] << 4) | (buf[5] >> 4); H = ((buf[5] & 15) << 8) | buf[6];
		snprintf(p, sizeof p, "%s.expect.nv12", argv[a]); f = fopen(p, "rb");
		fseek(f, 0, SEEK_END); sz = ftell(f); fseek(f, 0, SEEK_SET); expect = malloc((size_t)sz); fread(expect, 1, (size_t)sz, f); fclose(f);
		got = malloc((size_t)W * H * 3 / 2);
		snprintf(p, sizeof p, "%s.idx", argv[a]); f = fopen(p, "r");
		Xem2Pic *st = calloc(1, sizeof *st); size_t off, len; nframes = 0; xem2_reset_refs(&ctx);
		printf("%s (%dx%d)\n", argv[a], W, H);
		while (fscanf(f, "%zu %zu", &off, &len) == 2) {
			char why[160] = "";
			if (xem2_parse_sample(st, buf + off, len, cb, NULL, why, sizeof why) && why[0]) { printf("  parse: %s\n", why); bad++; }
		}
		fclose(f); free(st); free(buf); free(expect); free(got);
	}
	printf("submits %llu fails %llu\n%s\n", (unsigned long long)ctx.submits, (unsigned long long)ctx.fails, bad ? "M2 TEST FAILED" : "M2 TEST PASSED");
	xem2_ctx_free(&dev, &ctx); xej_close(&dev);
	return bad != 0;
}
