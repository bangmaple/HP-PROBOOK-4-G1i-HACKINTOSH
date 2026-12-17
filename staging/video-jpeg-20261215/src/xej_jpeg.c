// SPDX-License-Identifier: MIT
// xej_jpeg.c: see xej_jpeg.h.
#include "xej_jpeg.h"
#include <stdio.h>
#include <string.h>

#define FAIL(...) do { if (why) snprintf(why, whyn, __VA_ARGS__); return -1; } while (0)

static const uint8_t zz[64] = {   // zig-zag index -> raster index
	0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
	35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63 };

// ITU-T T.81 Annex K.3 tables (what an MJPEG frame without DHT means)
static const uint8_t k_dc_l_bits[16] = { 0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0 };
static const uint8_t k_dc_c_bits[16] = { 0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0 };
static const uint8_t k_dc_val[12] = { 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 };
static const uint8_t k_ac_l_bits[16] = { 0, 2, 1, 3, 3, 2, 4, 3, 5, 5, 4, 4, 0, 0, 1, 0x7d };
static const uint8_t k_ac_c_bits[16] = { 0, 2, 1, 2, 4, 4, 3, 4, 7, 5, 4, 4, 0, 1, 2, 0x77 };
static const uint8_t k_ac_l_val[162] = {
	0x01, 0x02, 0x03, 0x00, 0x04, 0x11, 0x05, 0x12, 0x21, 0x31, 0x41, 0x06, 0x13, 0x51, 0x61, 0x07, 0x22, 0x71, 0x14, 0x32, 0x81,
	0x91, 0xa1, 0x08, 0x23, 0x42, 0xb1, 0xc1, 0x15, 0x52, 0xd1, 0xf0, 0x24, 0x33, 0x62, 0x72, 0x82, 0x09, 0x0a, 0x16, 0x17, 0x18,
	0x19, 0x1a, 0x25, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x34, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47, 0x48,
	0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74, 0x75,
	0x76, 0x77, 0x78, 0x79, 0x7a, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99,
	0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba, 0xc2, 0xc3,
	0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe1, 0xe2, 0xe3, 0xe4, 0xe5,
	0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf1, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa };
static const uint8_t k_ac_c_val[162] = {
	0x00, 0x01, 0x02, 0x03, 0x11, 0x04, 0x05, 0x21, 0x31, 0x06, 0x12, 0x41, 0x51, 0x07, 0x61, 0x71, 0x13, 0x22, 0x32, 0x81, 0x08,
	0x14, 0x42, 0x91, 0xa1, 0xb1, 0xc1, 0x09, 0x23, 0x33, 0x52, 0xf0, 0x15, 0x62, 0x72, 0xd1, 0x0a, 0x16, 0x24, 0x34, 0xe1, 0x25,
	0xf1, 0x17, 0x18, 0x19, 0x1a, 0x26, 0x27, 0x28, 0x29, 0x2a, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3a, 0x43, 0x44, 0x45, 0x46, 0x47,
	0x48, 0x49, 0x4a, 0x53, 0x54, 0x55, 0x56, 0x57, 0x58, 0x59, 0x5a, 0x63, 0x64, 0x65, 0x66, 0x67, 0x68, 0x69, 0x6a, 0x73, 0x74,
	0x75, 0x76, 0x77, 0x78, 0x79, 0x7a, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8a, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97,
	0x98, 0x99, 0x9a, 0xa2, 0xa3, 0xa4, 0xa5, 0xa6, 0xa7, 0xa8, 0xa9, 0xaa, 0xb2, 0xb3, 0xb4, 0xb5, 0xb6, 0xb7, 0xb8, 0xb9, 0xba,
	0xc2, 0xc3, 0xc4, 0xc5, 0xc6, 0xc7, 0xc8, 0xc9, 0xca, 0xd2, 0xd3, 0xd4, 0xd5, 0xd6, 0xd7, 0xd8, 0xd9, 0xda, 0xe2, 0xe3, 0xe4,
	0xe5, 0xe6, 0xe7, 0xe8, 0xe9, 0xea, 0xf2, 0xf3, 0xf4, 0xf5, 0xf6, 0xf7, 0xf8, 0xf9, 0xfa };

typedef struct { int loaded; uint8_t bits[16]; uint8_t val[162]; int nval; } Huff;

int xej_parse(const uint8_t *j, size_t n, XejPic *p, char *why, size_t whyn)
{
	Huff dc[4], ac[4];
	memset(p, 0, sizeof *p); memset(dc, 0, sizeof dc); memset(ac, 0, sizeof ac);
	if (n < 4 || j[0] != 0xFF || j[1] != 0xD8) FAIL("no SOI");
	size_t i = 2;
	int sof = 0, sos = 0;
	uint8_t td[3] = { 0 }, ta[3] = { 0 };
	while (i + 4 <= n && !sos) {
		if (j[i] != 0xFF) FAIL("marker expected at %zu", i);
		uint8_t m = j[i + 1];
		if (m == 0xFF) { i++; continue; }                       // fill byte
		if (m == 0xD8 || m == 0x01 || (m >= 0xD0 && m <= 0xD7)) { i += 2; continue; }
		if (m == 0xD9) FAIL("EOI before SOS");
		size_t L = ((size_t)j[i + 2] << 8) | j[i + 3];
		if (L < 2 || i + 2 + L > n) FAIL("segment %02x truncated", m);
		const uint8_t *s = j + i + 4; size_t sl = L - 2;
		switch (m) {
		case 0xDB:                                               // DQT
			for (size_t k = 0; k < sl;) {
				int pq = s[k] >> 4, tq = s[k] & 15;
				if (pq != 0) FAIL("16-bit quantisation table");
				if (tq > 3 || k + 65 > sl) FAIL("bad DQT");
				for (int z = 0; z < 64; z++) p->q[tq][zz[z]] = s[k + 1 + z];
				p->qloaded |= 1 << tq; k += 65;
			}
			break;
		case 0xC0: case 0xC1: {                                  // baseline / extended sequential, Huffman
			if (sl < 6 || s[0] != 8) FAIL("not 8-bit");
			p->height = (s[1] << 8) | s[2]; p->width = (s[3] << 8) | s[4]; p->ncomp = s[5];
			if (p->ncomp != 3) FAIL("%d components", p->ncomp);
			if (sl < 6 + 3u * p->ncomp) FAIL("bad SOF");
			for (int c = 0; c < p->ncomp; c++) {
				p->comp_id[c] = s[6 + 3 * c]; p->hs[c] = s[7 + 3 * c] >> 4; p->vs[c] = s[7 + 3 * c] & 15; p->qsel[c] = s[8 + 3 * c] & 3;
			}
			sof = 1;
			break;
		}
		case 0xC2: case 0xC3: case 0xC5: case 0xC6: case 0xC7: case 0xC9: case 0xCA: case 0xCB: case 0xCD: case 0xCE: case 0xCF:
			FAIL("SOF%d (progressive/lossless/arithmetic)", m - 0xC0);
		case 0xC4:                                               // DHT
			for (size_t k = 0; k < sl;) {
				int tc = s[k] >> 4, th = s[k] & 15, tot = 0;
				if (tc > 1 || th > 3 || k + 17 > sl) FAIL("bad DHT");
				Huff *h = tc ? &ac[th] : &dc[th];
				memcpy(h->bits, s + k + 1, 16);
				for (int b = 0; b < 16; b++) tot += h->bits[b];
				if (tot > (tc ? 162 : 12) || k + 17 + tot > sl) FAIL("DHT too long");
				memset(h->val, 0, sizeof h->val); memcpy(h->val, s + k + 17, tot); h->nval = tot; h->loaded = 1;
				k += 17 + tot;
			}
			break;
		case 0xDD:                                               // DRI
			if (sl < 2) FAIL("bad DRI");
			p->restart = (s[0] << 8) | s[1];
			break;
		case 0xDA: {                                             // SOS
			if (!sof) FAIL("SOS before SOF");
			int ns = s[0];
			if (ns != p->ncomp) FAIL("non-interleaved scan (%d of %d)", ns, p->ncomp);
			if (sl < 1 + 2u * ns + 3) FAIL("bad SOS");
			for (int c = 0; c < ns; c++) {
				if (s[1 + 2 * c] != p->comp_id[c]) FAIL("scan component order");
				td[c] = s[2 + 2 * c] >> 4; ta[c] = s[2 + 2 * c] & 15;
				if (td[c] > 3 || ta[c] > 3) FAIL("bad table selector");
			}
			const uint8_t *e = s + 1 + 2 * ns;
			if (e[0] != 0 || e[1] != 63 || e[2] != 0) FAIL("not a sequential scan");
			p->data_off = (uint32_t)(i + 2 + L);
			sos = 1;
			break;
		}
		default: break;                                          // APPn, COM, DNL...
		}
		i += 2 + L;
	}
	if (!sos) FAIL("no SOS");
	if (p->width <= 0 || p->height <= 0 || p->width > 16384 || p->height > 16384) FAIL("size %dx%d", p->width, p->height);
	// layout the hardware path covers and NV12 output can carry
	if (p->hs[1] != 1 || p->vs[1] != 1 || p->hs[2] != 1 || p->vs[2] != 1) FAIL("chroma sampling %dx%d", p->hs[1], p->vs[1]);
	if (p->hs[0] == 2 && p->vs[0] == 2) p->chroma = XEJ_420;
	else if (p->hs[0] == 2 && p->vs[0] == 1) p->chroma = XEJ_422H2Y;
	else FAIL("luma sampling %dx%d", p->hs[0], p->vs[0]);
	for (int c = 0; c < 3; c++) if (!(p->qloaded >> p->qsel[c] & 1)) FAIL("missing DQT %d", p->qsel[c]);
	// Huffman: the hardware keeps one luma and one chroma set
	if (td[1] != td[2] || ta[1] != ta[2]) FAIL("Cb/Cr use different Huffman tables");
	int anyh = 0; for (int t = 0; t < 4; t++) anyh |= dc[t].loaded | ac[t].loaded;
	if (!anyh) {
		p->default_huff = 1;
		dc[0].loaded = ac[0].loaded = dc[1].loaded = ac[1].loaded = 1;
		memcpy(dc[0].bits, k_dc_l_bits, 16); memcpy(dc[0].val, k_dc_val, 12);
		memcpy(dc[1].bits, k_dc_c_bits, 16); memcpy(dc[1].val, k_dc_val, 12);
		memcpy(ac[0].bits, k_ac_l_bits, 16); memcpy(ac[0].val, k_ac_l_val, 162);
		memcpy(ac[1].bits, k_ac_c_bits, 16); memcpy(ac[1].val, k_ac_c_val, 162);
	}
	for (int set = 0; set < 2; set++) {
		int c = set ? 1 : 0;
		Huff *d = &dc[td[c]], *a = &ac[ta[c]];
		if (!d->loaded || !a->loaded) FAIL("missing DHT for component %d", c);
		for (int b = 12; b < 16; b++) if (d->bits[b]) FAIL("DC code longer than 12 bits");
		memcpy(p->dc_bits[set], d->bits, 16); memcpy(p->dc_val[set], d->val, 12);
		memcpy(p->ac_bits[set], a->bits, 16); memcpy(p->ac_val[set], a->val, 162);
	}
	// entropy-coded data: to the end of the buffer (the decoder stops at EOI / MCU count)
	p->data_len = (uint32_t)(n - p->data_off);
	int mw = 16, mh = p->chroma == XEJ_420 ? 16 : 8;
	p->mcus = ((p->width + mw - 1) / mw) * ((p->height + mh - 1) / mh);
	p->out_w = (p->width + 15) & ~15;
	p->out_h = (p->height + mh - 1) / mh * mh;
	return 0;
}

static int ensure(XejDev *d, XejBo *b, uint64_t size)
{
	if (b->handle && b->size >= size) return 0;
	xej_bo_free(d, b);
	return xej_bo_new(d, b, size);
}

#define MOCS_UC (5u << 1)      // MTL/ARL MOCS index 5: uncached (Mesa isl mocs.uncached)
#define CANARY  0x4A504547u     // 'JPEG'

int xej_decode(XejDev *d, XejCtx *c, const XejPic *p, const uint8_t *j, size_t n, int64_t timeout_ns, char *why, size_t whyn)
{
	c->pitch = ((uint32_t)p->out_w + 127) & ~127u;
	c->uv_row = ((uint32_t)p->out_h + 31) & ~31u;
	c->size = (uint64_t)c->pitch * (c->uv_row + ((((uint32_t)p->out_h / 2) + 31) & ~31u));   // whole Tile4 rows for both planes
	uint64_t outsz = c->size;
	uint64_t bitsz = (n + 4095) & ~4095ull;
	if (ensure(d, &c->bits, bitsz + 4096) || ensure(d, &c->out, outsz) || ensure(d, &c->batch, 8192)) FAIL("bo: %s", d->why);
	memcpy(c->bits.map, j, n);
	memset(c->bits.map + n, 0, 64);

	uint32_t *b = (uint32_t *)c->batch.map, k = 0;
	const uint32_t canary_off = 4096;
	b[canary_off / 4] = 0;
	// prologue (ANV gen12 MFX decode): invalidate the video pipeline caches, wake the MFX power well, sync
	b[k++] = 0x13000083; b[k++] = 0; b[k++] = 0; b[k++] = 0; b[k++] = 0;     // MI_FLUSH_DW, video pipeline cache invalidate
	b[k++] = 0x0E800000; b[k++] = 0x03000200;                                  // MI_FORCE_WAKEUP MFX power well (mask 0x300)
	b[k++] = 0x68000100;                                                       // MFX_WAIT sync
	// MFX_PIPE_MODE_SELECT: JPEG, decode, VLD, pre-deblocking output, long format
	b[k++] = 0x70000003;
	b[k++] = 3u | (1u << 8) | (1u << 17);
	b[k++] = 0; b[k++] = 0; b[k++] = 0;
	b[k++] = 0x68000100;                                                       // MFX_WAIT
	// MFX_SURFACE_STATE: the NV12 destination, linear; in JPEG mode SurfaceFormat is the JPEG output format code
	b[k++] = 0x70010004;
	b[k++] = 0;                                                                // surface id 0 (decoded picture)
	b[k++] = ((uint32_t)(p->out_h - 1) << 18) | ((uint32_t)(p->out_w - 1) << 4);
	b[k++] = ((c->pitch - 1) << 3) | (1u << 28) | 3u;                          // Tile4 (TileF: linear output is not written linearly on Xe_LPM+), interleave 0, NV12 (1)
	b[k++] = c->uv_row;                                                        // Y offset of U(Cb)
	b[k++] = c->uv_row;                                                        // Y offset of V(Cr)
	// MFX_PIPE_BUF_ADDR_STATE (68 dwords): only the pre-deblocking destination
	{
		uint32_t *s = b + k; memset(s, 0, 68 * 4);
		s[0] = 0x70020042;
		s[1] = (uint32_t)c->out.gpu; s[2] = (uint32_t)(c->out.gpu >> 32); s[3] = MOCS_UC;
		k += 68;
	}
	// MFX_IND_OBJ_BASE_ADDR_STATE (26 dwords): the bitstream object and its upper bound
	{
		uint32_t *s = b + k; memset(s, 0, 26 * 4);
		uint64_t ub = c->bits.gpu + bitsz;
		s[0] = 0x70030018;
		s[1] = (uint32_t)c->bits.gpu; s[2] = (uint32_t)(c->bits.gpu >> 32); s[3] = MOCS_UC;
		s[4] = (uint32_t)ub; s[5] = (uint32_t)(ub >> 32);
		k += 26;
	}
	// MFX_JPEG_PIC_STATE
	b[k++] = 0x77000001;
	b[k++] = (uint32_t)p->chroma | (1u << 8) /* NV12 */ | (p->chroma == XEJ_422H2Y ? 1u << 17 : 0) /* vertical down-sampling */;
	b[k++] = (uint32_t)(p->out_w / 8 - 1) | ((uint32_t)(p->out_h / 8 - 1) << 16);
	// MFX_QM_STATE per component (type = component index; matrix in raster order)
	for (int ci = 0; ci < 3; ci++) {
		b[k++] = 0x70070010;
		b[k++] = (uint32_t)ci;
		memcpy(b + k, p->q[p->qsel[ci]], 64); k += 16;
	}
	// MFX_JPEG_HUFF_TABLE_STATE: set 0 luma, set 1 chroma
	for (int set = 0; set < 2; set++) {
		uint8_t *t = (uint8_t *)(b + k);
		memset(t, 0, 53 * 4);
		b[k] = 0x77020033; b[k + 1] = (uint32_t)set;
		memcpy(t + 8, p->dc_bits[set], 12);
		memcpy(t + 20, p->dc_val[set], 12);
		memcpy(t + 32, p->ac_bits[set], 16);
		memcpy(t + 48, p->ac_val[set], 162);                               // 160 bytes + DW52 low 16 bits
		k += 53;
	}
	// MFD_JPEG_BSD_OBJECT: the single interleaved scan
	b[k++] = 0x77280004;
	b[k++] = p->data_len;
	b[k++] = p->data_off;
	b[k++] = 0;                                                                // scan position 0,0
	b[k++] = (uint32_t)p->mcus | (7u << 27) | (1u << 30);                      // Y|U|V, interleaved
	b[k++] = (uint32_t)p->restart;
	// drain, then a completion marker
	b[k++] = 0x13000003; b[k++] = 0; b[k++] = 0; b[k++] = 0; b[k++] = 0;     // MI_FLUSH_DW
	b[k++] = (0x20u << 23) | 2;                                                // MI_STORE_DWORD_IMM
	b[k++] = (uint32_t)(c->batch.gpu + canary_off); b[k++] = (uint32_t)((c->batch.gpu + canary_off) >> 32); b[k++] = CANARY;
	b[k++] = 0x05000000;                                                       // MI_BATCH_BUFFER_END
	if (k & 1) b[k++] = 0;
	if (k * 4 > canary_off) FAIL("batch overflow");

	XejBo *objs[] = { &c->bits, &c->out, &c->batch };
	c->submits++;
	int r = xej_exec(d, objs, 3, &c->batch, k * 4, timeout_ns);
	if (r) { c->fails++; FAIL("exec %d: %s", r, d->why); }
	if (((volatile uint32_t *)c->batch.map)[canary_off / 4] != CANARY) { c->fails++; FAIL("batch did not complete"); }
	c->cap_w = p->out_w; c->cap_h = p->out_h;
	return 0;
}

void xej_ctx_free(XejDev *d, XejCtx *c)
{
	xej_bo_free(d, &c->bits); xej_bo_free(d, &c->out); xej_bo_free(d, &c->batch);
}

// Tile4 (TileF): 4 KiB tiles of 128 B x 32 rows; within a tile the byte offset interleaves
// x[3:0] | y[1:0]<<4 | x[5:4]<<6 | y[2]<<8 | x[6]<<9 | y[4:3]<<10 (verified on the MFX output: xejtest/lay2.py)
static inline size_t t4off(uint32_t x, uint32_t y, uint32_t pitch)
{
	size_t tile = (size_t)(y >> 5) * (pitch >> 7) + (x >> 7);
	uint32_t xi = x & 127, yi = y & 31;
	return tile * 4096 + ((xi & 15) | ((yi & 3) << 4) | (((xi >> 4) & 3) << 6) | (((yi >> 2) & 1) << 8) | (((xi >> 6) & 1) << 9) | (((yi >> 3) & 3) << 10));
}

void xej_detile_plane(const uint8_t *src, uint32_t pitch, uint8_t *dst, size_t dpitch, uint32_t w, uint32_t h)
{
	for (uint32_t y = 0; y < h; y++) {
		uint8_t *d = dst + y * dpitch;
		for (uint32_t x = 0; x < w; x += 16) {            // 16-byte runs are contiguous in Tile4
			uint32_t n = w - x < 16 ? w - x : 16;
			memcpy(d + x, src + t4off(x, y, pitch), n);
		}
	}
}

void xej_detile_nv12(const XejCtx *c, const uint8_t *src, uint8_t *y, size_t ypitch, uint8_t *uv, size_t uvpitch, int w, int h)
{
	xej_detile_plane(src, c->pitch, y, ypitch, (uint32_t)w, (uint32_t)h);
	xej_detile_plane(src + (size_t)c->pitch * c->uv_row, c->pitch, uv, uvpitch, (uint32_t)((w + 1) & ~1), (uint32_t)((h + 1) / 2));
}
