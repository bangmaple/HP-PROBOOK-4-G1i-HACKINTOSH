// SPDX-License-Identifier: MIT
// xem2_mpeg2.c: MPEG-2 video VLD decode on the MFX engine (see xem2_mpeg2.h; offline-written, not yet run on the GPU).
#include "xem2_mpeg2.h"
#include "xej_jpeg.h"
#include <stdarg.h>
#include <stdio.h>
#include <string.h>

#define FAIL(...) do { if (why) snprintf(why, whyn, __VA_ARGS__); return -1; } while (0)
#define BADPIC(...) do { if (why) snprintf(why, whyn, __VA_ARGS__); return -2; } while (0)   // this picture only (stream damage, missing references after a seek)
#define MOCS_UC (5u << 1)      // MTL/ARL MOCS index 5: uncached (as xej_jpeg.c)
#define CANARY  0x4D504732u     // 'MPG2'

// ---- bit reader -------------------------------------------------------------------------------------------------
typedef struct { const uint8_t *p; size_t n, pos; } Br;   // pos in bits
static inline uint32_t peek(Br *b, int k)
{
	uint32_t v = 0;
	for (int i = 0; i < k; i++) {
		size_t bit = b->pos + (size_t)i;
		v = (v << 1) | ((bit >> 3) < b->n ? (b->p[bit >> 3] >> (7 - (bit & 7))) & 1 : 0);
	}
	return v;
}
static inline uint32_t get(Br *b, int k) { uint32_t v = peek(b, k); b->pos += (size_t)k; return v; }
static inline int over(const Br *b) { return b->pos > b->n * 8; }

// inverse zig-zag: raster index -> position in the (zig-zag ordered) bitstream matrix (intel/media-driver
// Mpeg2BasicFeature::m_mpeg2QuantMatrixScan)
static const uint8_t kScan[64] = {
	0, 1, 5, 6, 14, 15, 27, 28, 2, 4, 7, 13, 16, 26, 29, 42, 3, 8, 12, 17, 25, 30, 41, 43, 9, 11, 18, 24, 31, 40, 44, 53,
	10, 19, 23, 32, 39, 45, 52, 54, 20, 22, 33, 38, 46, 51, 55, 60, 21, 34, 37, 47, 50, 56, 59, 61, 35, 36, 48, 49, 57, 58, 62, 63 };
static const uint8_t kDefIntra[64] = {   // raster (ISO/IEC 13818-2 6.3.11)
	8, 16, 19, 22, 26, 27, 29, 34, 16, 16, 22, 24, 27, 29, 34, 37, 19, 22, 26, 27, 29, 34, 34, 38, 22, 22, 26, 27, 29, 34, 37, 40,
	22, 26, 27, 29, 32, 35, 40, 48, 26, 27, 29, 32, 35, 40, 48, 58, 26, 27, 29, 34, 38, 46, 56, 69, 27, 29, 35, 38, 46, 56, 69, 83 };

static void load_matrix(Br *b, uint8_t raster[64])
{
	uint8_t zz[64];
	for (int i = 0; i < 64; i++) zz[i] = (uint8_t)get(b, 8);
	for (int i = 0; i < 64; i++) raster[i] = zz[kScan[i]];
}

// macroblock_address_increment, ISO/IEC 13818-2 Table B.1: {code, length, value}; value 0 = macroblock_escape (+33)
static const struct { uint16_t code; uint8_t len, val; } kMbai[] = {
	{ 0x1, 1, 1 }, { 0x3, 3, 2 }, { 0x2, 3, 3 }, { 0x3, 4, 4 }, { 0x2, 4, 5 }, { 0x3, 5, 6 }, { 0x2, 5, 7 }, { 0x7, 7, 8 },
	{ 0x6, 7, 9 }, { 0xB, 8, 10 }, { 0xA, 8, 11 }, { 0x9, 8, 12 }, { 0x8, 8, 13 }, { 0x7, 8, 14 }, { 0x6, 8, 15 },
	{ 0x17, 10, 16 }, { 0x16, 10, 17 }, { 0x15, 10, 18 }, { 0x14, 10, 19 }, { 0x13, 10, 20 }, { 0x12, 10, 21 },
	{ 0x23, 11, 22 }, { 0x22, 11, 23 }, { 0x21, 11, 24 }, { 0x20, 11, 25 }, { 0x1F, 11, 26 }, { 0x1E, 11, 27 },
	{ 0x1D, 11, 28 }, { 0x1C, 11, 29 }, { 0x1B, 11, 30 }, { 0x1A, 11, 31 }, { 0x19, 11, 32 }, { 0x18, 11, 33 },
	{ 0x08, 11, 0 } };
static int mb_addr_inc(Br *b)
{
	int sum = 0;
	for (int guard = 0; guard < 64; guard++) {
		size_t k;
		for (k = 0; k < sizeof kMbai / sizeof *kMbai; k++)
			if (peek(b, kMbai[k].len) == kMbai[k].code) break;
		if (k == sizeof kMbai / sizeof *kMbai) return -1;
		b->pos += kMbai[k].len;
		if (!kMbai[k].val) { sum += 33; continue; }
		return sum + kMbai[k].val;
	}
	return -1;
}

// ---- headers ----------------------------------------------------------------------------------------------------
static int seq_header(Xem2Pic *st, Br *b, char *why, size_t whyn)
{
	st->width = (int)get(b, 12); st->height = (int)get(b, 12);
	get(b, 4); get(b, 4); get(b, 18); get(b, 1); get(b, 10); get(b, 1);   // aspect, frame rate, bit rate, marker, vbv, constrained
	if (get(b, 1)) load_matrix(b, st->intra_q); else memcpy(st->intra_q, kDefIntra, 64);
	if (get(b, 1)) load_matrix(b, st->nonintra_q); else memset(st->nonintra_q, 16, 64);
	if (over(b)) FAIL("truncated sequence header");
	st->have_seq = 1;                // complete once the sequence extension arrives (MPEG-1 has none: refused below)
	st->chroma_format = 0;
	return 0;
}

static int extension(Xem2Pic *st, Br *b, char *why, size_t whyn)
{
	int id = (int)get(b, 4);
	switch (id) {
	case 1:   // sequence extension
		st->profile_level = (int)get(b, 8);
		st->progressive_seq = (int)get(b, 1);
		st->chroma_format = (int)get(b, 2);
		st->width |= (int)get(b, 2) << 12; st->height |= (int)get(b, 2) << 12;
		break;
	case 2:   // sequence display extension: the colour description, for the output buffer's attachments
		get(b, 3);
		if (get(b, 1)) { get(b, 8); get(b, 8); st->matrix = (int)get(b, 8); }
		break;
	case 3:   // quant matrix extension
		if (get(b, 1)) load_matrix(b, st->intra_q);
		if (get(b, 1)) load_matrix(b, st->nonintra_q);
		break;    // chroma matrices only matter for 4:2:2/4:4:4 (refused)
	case 8:   // picture coding extension
		st->f_code[0][0] = (int)get(b, 4); st->f_code[0][1] = (int)get(b, 4);
		st->f_code[1][0] = (int)get(b, 4); st->f_code[1][1] = (int)get(b, 4);
		st->intra_dc_precision = (int)get(b, 2); st->picture_structure = (int)get(b, 2);
		st->top_field_first = (int)get(b, 1); st->frame_pred_frame_dct = (int)get(b, 1);
		st->concealment_mv = (int)get(b, 1); st->q_scale_type = (int)get(b, 1);
		st->intra_vlc_format = (int)get(b, 1); st->alternate_scan = (int)get(b, 1);
		st->repeat_first_field = (int)get(b, 1); get(b, 1); st->progressive_frame = (int)get(b, 1);
		if (!st->picture_structure) FAIL("picture_structure 0");
		break;
	case 5: case 9: case 10: FAIL("scalable MPEG-2 (extension %d) not covered", id);
	default: break;   // sequence/picture display, copyright: nothing for the decoder
	}
	if (over(b)) FAIL("truncated extension %d", id);
	return 0;
}

static int flush_pic(Xem2Pic *st, int *in_pic, const uint8_t *d, size_t n, xem2_pic_fn fn, void *ctx, char *why, size_t whyn)
{
	if (!*in_pic) return 0;
	*in_pic = 0;
	if (!st->nslices) FAIL("picture without slices");
	return fn(ctx, st, d, n);
}

int xem2_parse_sample(Xem2Pic *st, const uint8_t *d, size_t n, xem2_pic_fn fn, void *ctx, char *why, size_t whyn)
{
	int in_pic = 0, have_ext = 0;
	size_t i = 0;
	while (i + 4 <= n) {
		if (!(d[i] == 0 && d[i + 1] == 0 && d[i + 2] == 1)) { i++; continue; }
		uint8_t code = d[i + 3];
		size_t next = i + 4;
		while (next + 3 <= n && !(d[next] == 0 && d[next + 1] == 0 && d[next + 2] == 1)) next++;
		if (next + 3 > n) next = n;
		Br b = { d + i + 4, next - (i + 4), 0 };
		if (code >= 0x01 && code <= 0xAF) {
			if (!in_pic) FAIL("slice outside a picture");
			if (!have_ext) FAIL("MPEG-1 picture (no picture coding extension) not covered");
			if (st->nslices >= XEM2_MAX_SLICES) FAIL("too many slices");
			Br s = { d + i, next - i, 32 };
			int q = (int)get(&s, 5);
			if (get(&s, 1)) { get(&s, 1); get(&s, 7); while (get(&s, 1)) get(&s, 8); }
			uint32_t mboff = (uint32_t)s.pos;
			int inc = mb_addr_inc(&s);
			if (inc <= 0 || over(&s)) FAIL("slice %#x: bad macroblock_address_increment", code);
			if (mboff > 0xFFFF) FAIL("slice header too long");
			int k = st->nslices++;
			st->s[k].off = (uint32_t)i; st->s[k].len = (uint32_t)(next - i);
			st->s[k].mb_bitoff = (uint16_t)mboff; st->s[k].vpos = (uint8_t)(code - 1);
			st->s[k].hpos = (uint8_t)(inc - 1); st->s[k].qscale = (uint8_t)q;
		} else switch (code) {
		case 0xB3:
			if (flush_pic(st, &in_pic, d, n, fn, ctx, why, whyn)) return -1;
			if (seq_header(st, &b, why, whyn)) return -1;
			break;
		case 0xB5:
			if (extension(st, &b, why, whyn)) return -1;
			if (in_pic && (st->picture_structure)) have_ext = 1;
			break;
		case 0x00:
			if (flush_pic(st, &in_pic, d, n, fn, ctx, why, whyn)) return -1;
			if (!st->have_seq) FAIL("picture before any sequence header");
			if (st->chroma_format != 1) FAIL(st->chroma_format ? "chroma_format %d not covered (4:2:0 only)" : "MPEG-1 stream (no sequence extension) not covered", st->chroma_format);
			if (st->width < 16 || st->height < 16 || st->width > 2048 || st->height > 2048) FAIL("size %dx%d not covered", st->width, st->height);
			st->temporal_reference = (int)get(&b, 10);
			st->type = (int)get(&b, 3);
			if (st->type < 1 || st->type > 3) FAIL("picture_coding_type %d not covered", st->type);
			st->nslices = 0; st->picture_structure = 0; in_pic = 1; have_ext = 0;
			break;
		default: break;   // GOP, user data, sequence end
		}
		i = next;
	}
	return flush_pic(st, &in_pic, d, n, fn, ctx, why, whyn);
}

// ---- decode -----------------------------------------------------------------------------------------------------
static int ensure(XejDev *d, XejBo *b, uint64_t size)
{
	if (b->handle && b->size >= size) return 0;
	xej_bo_free(d, b);
	return xej_bo_new(d, b, size);
}

void xem2_reset_refs(Xem2Ctx *c) { c->fwd = c->bwd = -1; c->field_pending = 0; }

static inline void put64(uint32_t *s, uint64_t a) { s[0] = (uint32_t)a; s[1] = (uint32_t)(a >> 32); }

int xem2_decode_picture(XejDev *d, Xem2Ctx *c, const Xem2Pic *p, const uint8_t *data, size_t n, int64_t timeout_ns,
                        int *frame_done, int *out_idx, char *why, size_t whyn)
{
	*frame_done = 0;
	uint32_t wmb = ((uint32_t)p->width + 15) / 16;
	uint32_t hmb = p->progressive_seq ? ((uint32_t)p->height + 15) / 16 : 2 * (((uint32_t)p->height + 31) / 32);
	const int field = p->picture_structure != 3;
	const uint32_t rows = field ? hmb / 2 : hmb;               // macroblock rows of this picture
	if (c->cap_w != p->width || c->cap_h != p->height) {
		for (int i = 0; i < 3; i++) xej_bo_free(d, &c->surf[i]);
		xem2_reset_refs(c);
		c->cap_w = c->cap_h = 0;
	}
	c->wmb = wmb; c->hmb = hmb;
	c->pitch = (wmb * 16 + 127) & ~127u;
	c->uv_row = (hmb * 16 + 31) & ~31u;
	uint64_t surfsz = (uint64_t)c->pitch * (c->uv_row + ((hmb * 8 + 31) & ~31u));
	uint64_t bitsz = ((uint64_t)n + 64 + 4095) & ~4095ull;
	for (int i = 0; i < 3; i++) if (ensure(d, &c->surf[i], surfsz)) FAIL("bo: %s", d->why);
	if (ensure(d, &c->bits, bitsz) || ensure(d, &c->batch, 65536) ||
	    ensure(d, &c->dblk_row, (uint64_t)wmb * 7 * 64) || ensure(d, &c->bsd_row, (uint64_t)wmb * 64 * 2)) FAIL("bo: %s", d->why);
	c->cap_w = p->width; c->cap_h = p->height;

	// which picture is this: a frame, a first field, or the second field of c->cur
	int second = 0;
	if (field && c->field_pending) {
		second = 1;
	} else {
		if (c->field_pending) c->field_pending = 0;            // a first field without its second: dropped
		int cur = 0;
		while (cur == c->fwd || cur == c->bwd) cur++;
		c->cur = cur;
	}
	if (p->type == 3 && (c->fwd < 0 || c->bwd < 0)) BADPIC("B picture without two references");
	if (p->type == 2 && c->bwd < 0 && !second) BADPIC("P picture without a reference");

	// references, as Mpeg2DecodePicPkt; slot order is iHD's enum (decode_mpeg2_picture_packet.h):
	// 0 forward top, 1 backward top, 2 forward bottom, 3 backward bottom; default = destination
	enum { FT = 0, BT = 1, FB = 2, BB = 3 };
	uint64_t dst = c->surf[c->cur].gpu, ref[4] = { dst, dst, dst, dst };
	if (p->type == 2) {
		uint64_t f = c->bwd >= 0 ? c->surf[c->bwd].gpu : dst;   // P: the most recent I/P
		ref[FT] = ref[FB] = f;
		ref[BT] = ref[BB] = second ? dst : f;                    // iHD: backward = forward, or the current frame for a 2nd field
		// second field of a P frame: the opposite-parity field of this same frame is a forward reference
		// (iHD: topFieldFirst ? FwdRefTop : FwdRefBottom = destination; a 2nd field that is bottom means TFF)
		if (second) { if (p->picture_structure == 2) ref[FT] = dst; else ref[FB] = dst; }
	} else if (p->type == 3) {
		ref[FT] = ref[FB] = c->surf[c->fwd].gpu;                 // B: older reference forward, newer backward
		ref[BT] = ref[BB] = c->surf[c->bwd].gpu;
	}
	int tff = !field ? p->top_field_first : (second ? p->picture_structure == 2 : p->picture_structure == 1);

	// slices: positions, counts, and that they tile the picture
	uint32_t total = wmb * rows;
	struct { uint32_t start, count; } sl[XEM2_MAX_SLICES];
	for (int k = 0; k < p->nslices; k++) {
		uint32_t start = p->s[k].vpos * wmb + p->s[k].hpos, cnt;
		if (p->s[k].hpos >= wmb || p->s[k].vpos >= rows) BADPIC("slice %d outside the picture", k);
		if (k == p->nslices - 1) cnt = wmb - p->s[k].hpos;
		else cnt = (uint32_t)(p->s[k + 1].vpos * wmb + p->s[k + 1].hpos) - start;
		if ((int32_t)cnt <= 0) BADPIC("slices out of order");
		if (cnt > wmb - p->s[k].hpos) cnt = wmb - p->s[k].hpos;   // a slice never crosses a macroblock row in MPEG-2
		sl[k].start = start; sl[k].count = cnt;
	}
	if (sl[0].start != 0 || sl[p->nslices - 1].start + sl[p->nslices - 1].count != total)
		BADPIC("picture not fully covered by slices (concealment not implemented)");
	for (int k = 0; k + 1 < p->nslices; k++)
		if (sl[k].start + sl[k].count != sl[k + 1].start) BADPIC("slice gap at %u (concealment not implemented)", sl[k].start + sl[k].count);

	memcpy(c->bits.map, data, n);
	memset(c->bits.map + n, 0, 64);

	uint32_t *b = (uint32_t *)c->batch.map, k = 0;
	const uint32_t canary_off = 65536 - 64;
	b[canary_off / 4] = 0;
	b[k++] = 0x13000083; b[k++] = 0; b[k++] = 0; b[k++] = 0; b[k++] = 0;     // MI_FLUSH_DW, video pipeline cache invalidate
	b[k++] = 0x0E800000; b[k++] = 0x03000200;                                  // MI_FORCE_WAKEUP MFX power well
	b[k++] = 0x68000100;                                                       // MFX_WAIT
	// MFX_PIPE_MODE_SELECT: MPEG-2 (standard 0), decode, VLD, pre-deblocking output, DecoderShortFormatMode = 1 as iHD
	b[k++] = 0x70000003; b[k++] = (1u << 8) | (1u << 17); b[k++] = 0; b[k++] = 0; b[k++] = 0;
	b[k++] = 0x68000100;
	// MFX_SURFACE_STATE: NV12 (PLANAR_420_8, interleaved chroma), Tile4
	b[k++] = 0x70010004; b[k++] = 0;
	b[k++] = ((hmb * 16 - 1) << 18) | ((wmb * 16 - 1) << 4);
	b[k++] = 3u | ((c->pitch - 1) << 3) | (1u << 27) | (4u << 28);
	b[k++] = c->uv_row; b[k++] = c->uv_row;
	// MFX_PIPE_BUF_ADDR_STATE: destination, deblocking row store, references (DW19 + 2*i), reference MOCS (DW51)
	{
		uint32_t *s = b + k; memset(s, 0, 68 * 4);
		s[0] = 0x70020042;
		put64(s + 1, dst); s[3] = MOCS_UC;
		put64(s + 16, c->dblk_row.gpu); s[18] = MOCS_UC;
		for (int i = 0; i < 16; i++) put64(s + 19 + 2 * i, i < 4 ? ref[i] : dst);
		s[51] = MOCS_UC;
		k += 68;
	}
	// MFX_IND_OBJ_BASE_ADDR_STATE: the sample and its upper bound
	{
		uint32_t *s = b + k; memset(s, 0, 26 * 4);
		s[0] = 0x70030018;
		put64(s + 1, c->bits.gpu); s[3] = MOCS_UC;
		put64(s + 4, c->bits.gpu + bitsz);
		k += 26;
	}
	// MFX_BSP_BUF_BASE_ADDR_STATE: BSD/MPC row store
	{
		uint32_t *s = b + k; memset(s, 0, 10 * 4);
		s[0] = 0x70040008;
		put64(s + 1, c->bsd_row.gpu); s[3] = MOCS_UC;
		k += 10;
	}
	// MFX_MPEG2_PIC_STATE
	{
		uint32_t *s = b + k; memset(s, 0, 13 * 4);
		s[0] = 0x7300000b;
		s[1] = ((uint32_t)p->alternate_scan << 6) | ((uint32_t)p->intra_vlc_format << 7) | ((uint32_t)p->q_scale_type << 8) |
		       ((uint32_t)p->concealment_mv << 9) | ((uint32_t)p->frame_pred_frame_dct << 10) | ((uint32_t)tff << 11) |
		       ((uint32_t)p->picture_structure << 12) | ((uint32_t)p->intra_dc_precision << 14) |
		       ((uint32_t)p->f_code[0][0] << 16) | ((uint32_t)p->f_code[0][1] << 20) |
		       ((uint32_t)p->f_code[1][0] << 24) | ((uint32_t)p->f_code[1][1] << 28);
		s[2] = (uint32_t)p->type << 9;                                         // concealment modes 0 (iHD default)
		s[3] = (wmb - 1) | ((hmb - 1) << 16) | (1u << 31);                      // SliceConcealmentDisableBit
		s[4] = (3u << 1) | (1u << 4) | (5u << 8) | (1u << 12);                   // rounding as mhw_vdbox_mfx_impl.h
		k += 13;
	}
	// MFX_QM_STATE: intra (0), non-intra (1), raster order
	for (int t = 0; t < 2; t++) {
		b[k++] = 0x70070010; b[k++] = (uint32_t)t;
		memcpy(b + k, t ? p->nonintra_q : p->intra_q, 64); k += 16;
	}
	// MFD_MPEG2_BSD_OBJECT per slice (Mpeg2DecodeSlcPkt::AddCmd_MFD_MPEG2_BSD_OBJECT)
	for (int i = 0; i < p->nslices; i++) {
		if (k * 4 + 64 > canary_off) FAIL("batch overflow");
		uint32_t hb = p->s[i].mb_bitoff >> 3, len = p->s[i].len, end = sl[i].start + sl[i].count;
		if (len > 0x1FFE0) len = 0x1FFE0;
		int last = i == p->nslices - 1;
		b[k++] = 0x73280003;
		b[k++] = len - hb;
		b[k++] = p->s[i].off + hb;
		b[k++] = (p->s[i].mb_bitoff & 7u) | ((uint32_t)last << 3) | ((uint32_t)(end / wmb != p->s[i].vpos) << 4) | ((uint32_t)last << 5) |
		         (sl[i].count << 8) | ((uint32_t)p->s[i].vpos << 16) | ((uint32_t)p->s[i].hpos << 24);
		b[k++] = last ? (wmb << 8) : ((end % wmb) | ((end / wmb) << 8));
		b[k - 1] |= (uint32_t)p->s[i].qscale << 24;
	}
	b[k++] = 0x13000003; b[k++] = 0; b[k++] = 0; b[k++] = 0; b[k++] = 0;     // MI_FLUSH_DW
	b[k++] = (0x20u << 23) | 2;                                                // MI_STORE_DWORD_IMM
	put64(b + k, c->batch.gpu + canary_off); k += 2; b[k++] = CANARY;
	b[k++] = 0x05000000;                                                       // MI_BATCH_BUFFER_END
	if (k & 1) b[k++] = 0;
	if (k * 4 > canary_off) FAIL("batch overflow");

	XejBo *objs[] = { &c->bits, &c->surf[0], &c->surf[1], &c->surf[2], &c->dblk_row, &c->bsd_row, &c->batch };
	c->submits++;
	int r = xej_exec(d, objs, 7, &c->batch, k * 4, timeout_ns);
	if (r) { c->fails++; xem2_reset_refs(c); FAIL("exec %d: %s", r, d->why); }
	if (((volatile uint32_t *)c->batch.map)[canary_off / 4] != CANARY) { c->fails++; xem2_reset_refs(c); FAIL("batch did not complete"); }

	if (field && !second) { c->field_pending = 1; c->pending_ref = p->type != 3; return 0; }
	int is_ref = field ? c->pending_ref : p->type != 3;
	c->field_pending = 0;
	*frame_done = 1; *out_idx = c->cur;
	if (is_ref) { c->fwd = c->bwd; c->bwd = c->cur; }
	return 0;
}

void xem2_detile_nv12(const Xem2Ctx *c, int idx, uint8_t *y, size_t ypitch, uint8_t *uv, size_t uvpitch, int w, int h)
{
	const uint8_t *src = c->surf[idx].map;
	xej_detile_plane(src, c->pitch, y, ypitch, (uint32_t)w, (uint32_t)h);
	xej_detile_plane(src + (size_t)c->pitch * c->uv_row, c->pitch, uv, uvpitch, (uint32_t)((w + 1) & ~1), (uint32_t)((h + 1) / 2));
}

void xem2_ctx_free(XejDev *d, Xem2Ctx *c)
{
	for (int i = 0; i < 3; i++) xej_bo_free(d, &c->surf[i]);
	xej_bo_free(d, &c->bits); xej_bo_free(d, &c->batch); xej_bo_free(d, &c->dblk_row); xej_bo_free(d, &c->bsd_row);
	memset(c, 0, sizeof *c);
	xem2_reset_refs(c);
}
