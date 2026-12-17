// SPDX-License-Identifier: MIT
// jenc: tiny baseline JPEG encoder for test vectors (camera-like MJPEG): 4:2:0 or 4:2:2 (H2V1), optional restart
// interval, optional omission of DHT (MJPEG frames rely on the Annex K tables). Synthetic natural-ish content.
//   jenc out.jpg W H 420|422 quality restart(0=none) nodht(0|1) [seed]
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const uint8_t zz[64] = { 0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
	35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63 };
static const uint8_t qL[64] = { 16, 11, 10, 16, 24, 40, 51, 61, 12, 12, 14, 19, 26, 58, 60, 55, 14, 13, 16, 24, 40, 57, 69, 56, 14, 17, 22, 29, 51, 87, 80, 62,
	18, 22, 37, 56, 68, 109, 103, 77, 24, 35, 55, 64, 81, 104, 113, 92, 49, 64, 78, 87, 103, 121, 120, 101, 72, 92, 95, 98, 112, 100, 103, 99 };
static const uint8_t qC[64] = { 17, 18, 24, 47, 99, 99, 99, 99, 18, 21, 26, 66, 99, 99, 99, 99, 24, 26, 56, 99, 99, 99, 99, 99, 47, 66, 99, 99, 99, 99, 99, 99,
	99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99, 99 };
static const uint8_t dcLb[16] = { 0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0 }, dcCb[16] = { 0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0 };
static const uint8_t dcV[12] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 };
static const uint8_t acLb[16] = { 0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d }, acCb[16] = { 0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77 };
static const uint8_t acLv[162] = { 0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81,
	0x91, 0xa1, 0x08, 0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0a, 0x16, 0x17, 0x18, 0x19, 0x1a, 0x25, 0x26,
	0x27, 0x28, 0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58,
	0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89,
	0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7,
	0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2, 0xe3, 0xe4,
	0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa };
static const uint8_t acCv[162] = { 0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81,
	0x08, 0x14, 0x42, 0x91, 0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1, 0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25, 0xf1, 0x17, 0x18,
	0x19, 0x1a, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56,
	0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86,
	0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4,
	0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe2,
	0xe3, 0xe4, 0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa };

typedef struct { uint16_t code[256]; uint8_t len[256]; } HT;
static void mkht(HT *h, const uint8_t *bits, const uint8_t *val)
{
	int code = 0, k = 0;
	for (int l = 1; l <= 16; l++) { for (int i = 0; i < bits[l - 1]; i++) { h->code[val[k]] = code; h->len[val[k]] = l; code++; k++; } code <<= 1; }
}
static uint8_t *out; static size_t on; static uint32_t bb; static int bn;
static void put8(int v) { out[on++] = (uint8_t)v; }
static void put16(int v) { put8(v >> 8); put8(v & 255); }
static void putbits(uint32_t v, int n) { while (n--) { bb = (bb << 1) | ((v >> n) & 1); if (++bn == 8) { put8(bb & 255); if ((bb & 255) == 0xFF) put8(0); bb = 0; bn = 0; } } }
static void flushbits(void) { while (bn) putbits(1, 1); }
static int nbits(int v) { v = abs(v); int n = 0; while (v) { n++; v >>= 1; } return n; }
static void enc_block(const float *blk, const uint8_t *q, int *pdc, const HT *dc, const HT *ac)
{
	float co[64]; int qv[64];
	for (int u = 0; u < 8; u++) for (int v = 0; v < 8; v++) {
		double s = 0;
		for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++) s += blk[y * 8 + x] * cos((2 * x + 1) * v * M_PI / 16) * cos((2 * y + 1) * u * M_PI / 16);
		double cu = u ? 1 : M_SQRT1_2, cv = v ? 1 : M_SQRT1_2; co[u * 8 + v] = (float)(0.25 * cu * cv * s);
	}
	for (int i = 0; i < 64; i++) qv[i] = (int)lrintf(co[zz[i]] / q[zz[i]]);
	int d = qv[0] - *pdc; *pdc = qv[0]; int n = nbits(d);
	putbits(dc->code[n], dc->len[n]); if (n) putbits(d < 0 ? d - 1 + (1 << n) : d, n);
	int run = 0;
	for (int i = 1; i < 64; i++) {
		if (!qv[i]) { run++; continue; }
		while (run > 15) { putbits(ac->code[0xF0], ac->len[0xF0]); run -= 16; }
		int a = qv[i], m = nbits(a), sym = (run << 4) | m;
		putbits(ac->code[sym], ac->len[sym]); putbits(a < 0 ? a - 1 + (1 << m) : a, m); run = 0;
	}
	if (run) putbits(ac->code[0], ac->len[0]);
}
static void dht(int cls, int id, const uint8_t *bits, const uint8_t *val)
{
	int t = 0; for (int i = 0; i < 16; i++) t += bits[i];
	put16(0xFFC4); put16(2 + 17 + t); put8(cls << 4 | id); for (int i = 0; i < 16; i++) put8(bits[i]); for (int i = 0; i < t; i++) put8(val[i]);
}
int main(int argc, char **argv)
{
	if (argc < 8) { fprintf(stderr, "usage: jenc out.jpg W H 420|422 quality restart nodht [seed]\n"); return 1; }
	int W = atoi(argv[2]), H = atoi(argv[3]), s422 = atoi(argv[4]) == 422, qual = atoi(argv[5]), rst = atoi(argv[6]), nodht = atoi(argv[7]);
	unsigned seed = argc > 8 ? (unsigned)atoi(argv[8]) : 1;
	int scale = qual < 50 ? 5000 / qual : 200 - 2 * qual;
	uint8_t ql[64], qc[64];
	for (int i = 0; i < 64; i++) { int a = (qL[i] * scale + 50) / 100, b = (qC[i] * scale + 50) / 100; ql[i] = a < 1 ? 1 : a > 255 ? 255 : a; qc[i] = b < 1 ? 1 : b > 255 ? 255 : b; }
	float *Y = malloc(sizeof(float) * W * H), *Cb = malloc(sizeof(float) * W * H), *Cr = malloc(sizeof(float) * W * H);
	for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {   // smooth gradients, a few edges, mild noise (camera-like)
		seed = seed * 1664525 + 1013904223; float n = (float)((seed >> 24) % 9) - 4;
		float r = 128 + 100 * sinf(x * 0.013f) * cosf(y * 0.021f) + ((x / 97 + y / 61) % 2 ? 30 : -30) + n;
		float g = 128 + 90 * cosf((x + y) * 0.009f) + n, b = 128 + 80 * sinf(y * 0.017f + x * 0.004f) - n;
		r = r < 0 ? 0 : r > 255 ? 255 : r; g = g < 0 ? 0 : g > 255 ? 255 : g; b = b < 0 ? 0 : b > 255 ? 255 : b;
		Y[y * W + x] = 0.299f * r + 0.587f * g + 0.114f * b;
		Cb[y * W + x] = -0.168736f * r - 0.331264f * g + 0.5f * b + 128; Cr[y * W + x] = 0.5f * r - 0.418688f * g - 0.081312f * b + 128;
		{ const char *pt = getenv("JENC_PAT"); int pat = pt ? atoi(pt) : 0;
		  if (pat) { Cb[y * W + x] = Cr[y * W + x] = 128; Y[y * W + x] = pat == 1 ? 100 : pat == 2 ? (x * 4) % 256 : pat == 3 ? (y * 4) % 256 : pat == 6 ? 16 * ((x / 8) % 16) : pat == 7 ? 16 * ((y / 8) % 16) : ((x / 8 + y / 8) % 2 ? 200 : 50); if (pat == 5) { Y[y * W + x] = 100; Cb[y * W + x] = 60; Cr[y * W + x] = 200; } } }
	}
	out = malloc((size_t)W * H * 4 + 4096);
	put16(0xFFD8);
	put16(0xFFDB); put16(2 + 65 * 2); put8(0); for (int i = 0; i < 64; i++) put8(ql[zz[i]]); put8(1); for (int i = 0; i < 64; i++) put8(qc[zz[i]]);
	put16(0xFFC0); put16(17); put8(8); put16(H); put16(W); put8(3);
	put8(1); put8(s422 ? 0x21 : 0x22); put8(0); put8(2); put8(0x11); put8(1); put8(3); put8(0x11); put8(1);
	if (!nodht) { dht(0, 0, dcLb, dcV); dht(1, 0, acLb, acLv); dht(0, 1, dcCb, dcV); dht(1, 1, acCb, acCv); }
	if (rst) { put16(0xFFDD); put16(4); put16(rst); }
	put16(0xFFDA); put16(12); put8(3); put8(1); put8(0x00); put8(2); put8(0x11); put8(3); put8(0x11); put8(0); put8(63); put8(0);
	HT hdl = { 0 }, hal = { 0 }, hdc = { 0 }, hac = { 0 }; mkht(&hdl, dcLb, dcV); mkht(&hal, acLb, acLv); mkht(&hdc, dcCb, dcV); mkht(&hac, acCb, acCv);
	int mw = 16, mh = s422 ? 8 : 16, mx = (W + mw - 1) / mw, my = (H + mh - 1) / mh, dy = 0, dcb = 0, dcr = 0, nm = 0, rn = 0;
	float blk[64];
	for (int m = 0; m < mx * my; m++) {
		if (rst && m && m % rst == 0) { flushbits(); put16(0xFFD0 + (rn++ & 7)); dy = dcb = dcr = 0; }
		int bx = (m % mx) * mw, by = (m / mx) * mh;
		for (int v = 0; v < mh / 8; v++) for (int h = 0; h < 2; h++) {
			for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++) {
				int px = bx + h * 8 + x, py = by + v * 8 + y; px = px < W ? px : W - 1; py = py < H ? py : H - 1;
				blk[y * 8 + x] = Y[py * W + px] - 128;
			}
			enc_block(blk, ql, &dy, &hdl, &hal);
		}
		for (int c = 0; c < 2; c++) {
			float *P = c ? Cr : Cb;
			for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++) {
				float s = 0; int k = 0;
				for (int yy = 0; yy < mh / 8; yy++) for (int xx = 0; xx < 2; xx++) {
					int px = bx + x * 2 + xx, py = by + y * (mh / 8) + yy; px = px < W ? px : W - 1; py = py < H ? py : H - 1; s += P[py * W + px]; k++;
				}
				blk[y * 8 + x] = s / k - 128;
			}
			enc_block(blk, qc, c ? &dcr : &dcb, &hdc, &hac);
		}
		nm++;
	}
	flushbits(); put16(0xFFD9);
	if (getenv("JENC_SRC")) { FILE *g = fopen(getenv("JENC_SRC"), "wb"); for (int i = 0; i < W * H; i++) { int v = (int)lrintf(Y[i]); fputc(v < 0 ? 0 : v > 255 ? 255 : v, g); } fclose(g); }
	FILE *f = fopen(argv[1], "wb"); fwrite(out, 1, on, f); fclose(f);
	printf("%s: %dx%d %s q%d restart %d %s, %d MCUs, %zu bytes\n", argv[1], W, H, s422 ? "4:2:2" : "4:2:0", qual, rst, nodht ? "no DHT" : "DHT", nm, on);
	return 0;
}
