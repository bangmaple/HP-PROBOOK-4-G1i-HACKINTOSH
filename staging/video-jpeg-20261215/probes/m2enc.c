// SPDX-License-Identifier: MIT
// m2enc: tiny MPEG-2 (Main profile, 4:2:0) test-stream writer for the MFX MPEG-2 path, with the exact expected output.
// No encoder exists on this machine (no ffmpeg), and the content is chosen so the expected pictures are known exactly:
//   intra macroblocks carry only DC coefficients (each 8x8 block is flat: value = its DC level), and predicted
//   macroblocks are "not coded" with zero motion vectors (a copy, or for B interpolated the rounded average).
//   m2enc prog  W H out.m2v   I(A) I(B) B(avg(A,B), interpolated) P(copy of B)      progressive frame pictures
//   m2enc field W H out.m2v   I field pair (top A, bottom B), P field pair (copy)     interlaced field pictures
//   m2enc mpeg1 W H out.m2v   as prog, MPEG-1 syntax (no extensions): a stream the MFX path refuses, for hand-over tests
// Writes out.m2v (one sample per frame; out.m2v.idx: "offset length" per sample) and out.m2v.expect.nv12 (the
// expected NV12 picture of every sample, in decode order, W x H each).
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

typedef struct { uint8_t *p; size_t cap, bits; } Bw;
static void put(Bw *b, uint32_t v, int n)
{
	for (int i = n - 1; i >= 0; i--) {
		if ((b->bits >> 3) >= b->cap) {
			size_t nc = b->cap ? b->cap * 2 : 65536;
			b->p = realloc(b->p, nc); memset(b->p + b->cap, 0, nc - b->cap); b->cap = nc;
		}
		if ((v >> i) & 1) b->p[b->bits >> 3] |= (uint8_t)(0x80 >> (b->bits & 7));
		else b->p[b->bits >> 3] &= (uint8_t)~(0x80 >> (b->bits & 7));
		b->bits++;
	}
}
static void align(Bw *b) { while (b->bits & 7) put(b, 0, 1); }
static void sc(Bw *b, uint8_t code) { align(b); put(b, 0x000001, 24); put(b, code, 8); }

static const struct { uint16_t code; uint8_t len; } kLumSize[12] = { {4,3},{0,2},{1,2},{5,3},{6,3},{14,4},{30,5},{62,6},{126,7},{254,8},{510,9},{511,9} };
static const struct { uint16_t code; uint8_t len; } kChrSize[12] = { {0,2},{1,2},{2,2},{6,3},{14,4},{30,5},{62,6},{126,7},{254,8},{510,9},{1022,10},{1023,10} };
static const struct { uint16_t code; uint8_t len; } kInc[34] = { {0,0},{1,1},{3,3},{2,3},{3,4},{2,4},{3,5},{2,5},{7,7},{6,7},{11,8},{10,8},{9,8},{8,8},{7,8},{6,8},
	{23,10},{22,10},{21,10},{20,10},{19,10},{18,10},{35,11},{34,11},{33,11},{32,11},{31,11},{30,11},{29,11},{28,11},{27,11},{26,11},{25,11},{24,11} };
static void inc(Bw *b, int n) { while (n > 33) { put(b, 0x08, 11); n -= 33; } put(b, kInc[n].code, kInc[n].len); }
static void dc(Bw *b, int chroma, int diff)
{
	int a = diff < 0 ? -diff : diff, size = 0;
	while (a >> size) size++;
	if (chroma) put(b, kChrSize[size].code, kChrSize[size].len); else put(b, kLumSize[size].code, kLumSize[size].len);
	if (size) put(b, (uint32_t)(diff > 0 ? diff : diff + (1 << size) - 1), size);
}

static int W, H, WMB, HMB, FIELD, MPEG1;
// pattern values per picture id (0: A, 1: B), macroblock (x, y in this picture's MB rows), block (0-3 Y, 4 Cb, 5 Cr)
static int pat(int id, int mx, int my, int blk)
{
	if (blk < 4) return 16 + ((mx * 7 + my * 13 + blk * 29 + id * 101) % 220);
	if (blk == 4) return 40 + ((mx * 11 + id * 50) % 170);
	return 40 + ((my * 17 + id * 90) % 170);
}

static void seq(Bw *b)
{
	sc(b, 0xB3);
	put(b, (uint32_t)W, 12); put(b, (uint32_t)H, 12); put(b, 1, 4); put(b, 3, 4); put(b, 20000, 18); put(b, 1, 1); put(b, 112, 10); put(b, 0, 1);
	put(b, 0, 1); put(b, 0, 1);                                   // default matrices
	if (MPEG1) { sc(b, 0xB8); put(b, 0, 12); put(b, 1, 1); put(b, 0, 12); put(b, 1, 1); put(b, 0, 1); return; }
	sc(b, 0xB5); put(b, 1, 4); put(b, 0x48, 8); put(b, FIELD ? 0 : 1, 1); put(b, 1, 2); put(b, 0, 2); put(b, 0, 2);
	put(b, 0, 12); put(b, 1, 1); put(b, 0, 8); put(b, 0, 1); put(b, 0, 2); put(b, 0, 5);
	sc(b, 0xB8); put(b, 0, 12); put(b, 1, 1); put(b, 0, 12); put(b, 1, 1); put(b, 0, 1);   // GOP: time code (marker), closed_gop, broken_link
}

// type 1/2/3; structure 3 frame, 1 top, 2 bottom; mode: I pattern id / P copy / B interpolated
static void picture(Bw *b, int tref, int type, int structure, int id)
{
	sc(b, 0x00);
	put(b, (uint32_t)tref, 10); put(b, (uint32_t)type, 3); put(b, 0xFFFF, 16);
	if (type >= 2) { put(b, 0, 1); put(b, MPEG1 ? 1 : 7, 3); }   // MPEG-1: the f_code itself (1); MPEG-2: 111
	if (type == 3) { put(b, 0, 1); put(b, MPEG1 ? 1 : 7, 3); }
	put(b, 0, 1);
	if (!MPEG1) {
	sc(b, 0xB5); put(b, 8, 4);
	int fc = type >= 2 ? 1 : 15, bc = type == 3 ? 1 : 15;
	put(b, (uint32_t)fc, 4); put(b, (uint32_t)fc, 4); put(b, (uint32_t)bc, 4); put(b, (uint32_t)bc, 4);
	put(b, 0, 2); put(b, (uint32_t)structure, 2); put(b, structure == 3 && FIELD ? 1 : 0, 1);   // dc precision, structure, tff
	put(b, structure == 3 && !FIELD ? 1 : 0, 1);                  // frame_pred_frame_dct
	put(b, 0, 1); put(b, 0, 1); put(b, 0, 1); put(b, 0, 1); put(b, 0, 1);   // concealment, q_scale_type, intra_vlc, alt scan, rff
	put(b, FIELD ? 0 : 1, 1); put(b, FIELD ? 0 : 1, 1); put(b, 0, 1);        // chroma_420_type, progressive_frame, composite
	}
	int rows = structure == 3 ? HMB : HMB / 2;
	for (int my = 0; my < rows; my++) {
		sc(b, (uint8_t)(my + 1));
		put(b, 8, 5); put(b, 0, 1);                                   // quantiser_scale_code, extra_bit_slice
		if (type == 1) {
			int py = 128, pcb = 128, pcr = 128;
			for (int mx = 0; mx < WMB; mx++) {
				inc(b, 1); put(b, 1, 1);                              // macroblock_type: intra
				if (structure == 3 && FIELD) put(b, 0, 1);            // dct_type (frame picture, frame_pred_frame_dct 0)
				for (int k = 0; k < 6; k++) {
					int v = pat(id, mx, my, k), *pr = k < 4 ? &py : k == 4 ? &pcb : &pcr;
					dc(b, k >= 4, v - *pr); *pr = v;
					put(b, 2, 2);                                     // EOB (table B.14)
				}
			}
		} else {
			for (int e = 0; e < (WMB > 1 ? 2 : 1); e++) {         // first and last macroblock coded, the rest skipped
				inc(b, e ? WMB - 1 : 1);
				if (type == 2) put(b, 1, 3); else put(b, 2, 2);      // P: MC not coded '001'; B: interpolated not coded '10'
				int dirs = type == 3 ? 2 : 1;
				if (structure != 3) put(b, 1, 2);                     // field_motion_type: field-based
				for (int dir = 0; dir < dirs; dir++) {
					if (structure != 3) put(b, structure == 2 ? 1 : 0, 1);   // motion_vertical_field_select: same parity
					put(b, 1, 1); put(b, 1, 1);                       // motion_code 0, 0
				}
			}
		}
	}
}

// expected NV12 of an I picture (frame: id; field pair: top id0 / bottom id1)
static void expect_i(uint8_t *y, uint8_t *uv, int field, int id0, int id1)
{
	for (int py = 0; py < H; py++) for (int px = 0; px < W; px++) {
		int mx = px / 16, bx = (px % 16) / 8, id = id0, ly = py;
		if (field) { id = (py & 1) ? id1 : id0; ly = py / 2; }
		int my = ly / 16, by = (ly % 16) / 8;
		y[py * W + px] = (uint8_t)pat(id, mx, my, by * 2 + bx);
	}
	for (int cy = 0; cy < H / 2; cy++) for (int cx = 0; cx < W / 2; cx++) {
		int mx = cx / 8, id = id0, ly = cy;
		if (field) { id = (cy & 1) ? id1 : id0; ly = cy / 2; }
		int my = ly / 8;
		uv[cy * W + 2 * cx] = (uint8_t)pat(id, mx, my, 4);
		uv[cy * W + 2 * cx + 1] = (uint8_t)pat(id, mx, my, 5);
	}
}

int main(int argc, char **argv)
{
	if (argc < 5) { fprintf(stderr, "usage: m2enc prog|field W H out.m2v\n"); return 1; }
	FIELD = !strcmp(argv[1], "field"); MPEG1 = !strcmp(argv[1], "mpeg1"); W = atoi(argv[2]); H = atoi(argv[3]);
	if (W < 16 || H < 32 || W % 16 || H % 32 || W > 1920 || H > 1088) { fprintf(stderr, "W multiple of 16, H multiple of 32\n"); return 1; }
	WMB = W / 16; HMB = H / 16;
	char path[1024];
	FILE *f = fopen(argv[4], "wb");
	snprintf(path, sizeof path, "%s.idx", argv[4]); FILE *fi = fopen(path, "w");
	snprintf(path, sizeof path, "%s.expect.nv12", argv[4]); FILE *fe = fopen(path, "wb");
	size_t fs = (size_t)W * H * 3 / 2, off = 0;
	uint8_t *A = malloc(fs), *B = malloc(fs), *C = malloc(fs);
	int nsamples = 0;
	for (int s = 0; s < 4; s++) {
		Bw b = { 0 };
		if (s == 0) seq(&b);
		if (!FIELD) {
			// decode order: I(A, t0) I(B, t2) B(avg, t1) P(copy of B, t3)
			if (s == 0) { picture(&b, 0, 1, 3, 0); expect_i(A, A + W * H, 0, 0, 0); fwrite(A, 1, fs, fe); }
			if (s == 1) { picture(&b, 2, 1, 3, 1); expect_i(B, B + W * H, 0, 1, 1); fwrite(B, 1, fs, fe); }
			if (s == 2) { picture(&b, 1, 3, 3, 0); for (size_t i = 0; i < fs; i++) C[i] = (uint8_t)((A[i] + B[i] + 1) >> 1); fwrite(C, 1, fs, fe); }
			if (s == 3) { picture(&b, 3, 2, 3, 0); fwrite(B, 1, fs, fe); }
		} else {
			if (s >= 2) break;
			// field pairs: I top A + I bottom B; then P top + P bottom copying the same parity
			if (s == 0) { picture(&b, 0, 1, 1, 0); picture(&b, 0, 1, 2, 1); expect_i(A, A + W * H, 1, 0, 1); fwrite(A, 1, fs, fe); }
			if (s == 1) { picture(&b, 1, 2, 1, 0); picture(&b, 1, 2, 2, 0); fwrite(A, 1, fs, fe); }
		}
		if (s == (FIELD ? 1 : 3)) sc(&b, 0xB7);
		align(&b);
		fwrite(b.p, 1, b.bits / 8, f);
		fprintf(fi, "%zu %zu\n", off, b.bits / 8);
		off += b.bits / 8; nsamples++;
		free(b.p);
	}
	fclose(f); fclose(fi); fclose(fe);
	printf("%s: %s %dx%d, %d samples, %zu bytes\n", argv[4], argv[1], W, H, nsamples, off);
	return 0;
}
