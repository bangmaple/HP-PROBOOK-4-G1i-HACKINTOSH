// m2parse: offline check of the MPEG-2 header/slice parser (xem2_parse_sample) on m2enc streams; no device.
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../src/xem2_mpeg2.h"
static int npics, bad, wantrows_frame;
static int cb(void *ctx, const Xem2Pic *p, const uint8_t *d, size_t n)
{
	int field = p->picture_structure != 3, want = field ? wantrows_frame / 2 : wantrows_frame;
	printf("  pic %d: type %d struct %d %dx%d prog_seq %d tff %d fpfd %d fcode %d%d%d%d slices %d",
	       npics++, p->type, p->picture_structure, p->width, p->height, p->progressive_seq, p->top_field_first,
	       p->frame_pred_frame_dct, p->f_code[0][0], p->f_code[0][1], p->f_code[1][0], p->f_code[1][1], p->nslices);
	int ok = p->nslices == want;
	for (int k = 0; k < p->nslices; k++) ok &= p->s[k].hpos == 0 && p->s[k].vpos == k && p->s[k].qscale == 8 && p->s[k].mb_bitoff == 38 && d[p->s[k].off + 3] == k + 1;
	printf(" first slice off %u len %u mb_bitoff %u -> %s\n", p->s[0].off, p->s[0].len, p->s[0].mb_bitoff, ok ? "ok" : "BAD");
	bad += !ok;
	return 0;
}
int main(int argc, char **argv)
{
	for (int a = 1; a < argc; a++) {
		char ip[1024]; snprintf(ip, sizeof ip, "%s.idx", argv[a]);
		FILE *f = fopen(argv[a], "rb"), *fi = fopen(ip, "r");
		if (!f || !fi) { printf("%s: missing\n", argv[a]); return 1; }
		fseek(f, 0, SEEK_END); long sz = ftell(f); fseek(f, 0, SEEK_SET);
		uint8_t *buf = malloc((size_t)sz); fread(buf, 1, (size_t)sz, f); fclose(f);
		Xem2Pic *st = calloc(1, sizeof *st);
		size_t off, len; npics = 0;
		printf("%s\n", argv[a]);
		while (fscanf(fi, "%zu %zu", &off, &len) == 2) {
			char why[160] = "";
			if (!st->have_seq) { /* rows known after the first header: peek the size */ int w = (buf[4] << 4) | (buf[5] >> 4), h = ((buf[5] & 15) << 8) | buf[6]; (void)w;
				wantrows_frame = strstr(argv[a], "field") ? 2 * ((h + 31) / 32) : (h + 15) / 16; }
			if (xem2_parse_sample(st, buf + off, len, cb, NULL, why, sizeof why)) { printf("  parse error: %s\n", why); bad++; }
		}
		fclose(fi); free(st); free(buf);
	}
	printf("%s\n", bad ? "PARSE TEST FAILED" : "PARSE TEST PASSED");
	return bad != 0;
}
