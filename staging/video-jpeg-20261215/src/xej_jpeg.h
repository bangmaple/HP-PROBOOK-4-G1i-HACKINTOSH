// SPDX-License-Identifier: MIT
// xej_jpeg.h: baseline JPEG on the media GT's MFX JPEG decoder (Arc 140T, Xe_LPM+ media 13.x).
// The command sequence and field layouts follow intel/media-driver (MIT): JpegDecodePicPktM12::Execute,
// mhw_vdbox_mfx_impl.h and mhw_vdbox_mfx_hwcmd_xe_lpm_plus.h (MTL/ARL), with ANV's gen12 MFX prologue.
#ifndef XEJ_JPEG_H
#define XEJ_JPEG_H
#include <stddef.h>
#include <stdint.h>
#include "xej_drm.h"

enum { XEJ_400 = 0, XEJ_420 = 1, XEJ_422H2Y = 2, XEJ_444 = 3, XEJ_411 = 4, XEJ_422V2Y = 5 };

typedef struct {
	int width, height;          // frame size from SOF
	int chroma;                 // XEJ_* (input format of MFX_JPEG_PIC_STATE)
	int ncomp;
	uint8_t comp_id[3], qsel[3], hs[3], vs[3];
	uint8_t q[4][64];           // quantisation tables, raster order (de-zigzagged)
	int qloaded;                // bitmask
	// two Huffman table sets as the hardware has them: [0] luma, [1] chroma (both chroma components must share)
	uint8_t dc_bits[2][16], dc_val[2][12], ac_bits[2][16], ac_val[2][162];
	int restart;                // DRI
	uint32_t data_off, data_len;// entropy-coded data of the (single) scan
	int mcus;                   // MCUs in the scan
	int out_w, out_h;           // MCU-aligned output size (dest surface)
	int default_huff;           // DHT absent: the Annex K tables (MJPEG / AVI1 / 'dmb1')
} XejPic;

// Parses a baseline (SOF0/SOF1, 8-bit, Huffman), single interleaved scan JPEG whose layout the hardware path
// covers (4:2:0 or 4:2:2 H2V1, 3 components; Cb/Cr sharing one Huffman table pair). 0, or -1 and why.
int xej_parse(const uint8_t *j, size_t n, XejPic *p, char *why, size_t whyn);

typedef struct {
	XejBo bits, out, batch;
	uint32_t pitch, uv_row;     // NV12 output layout in `out`: Y at 0 (pitch x uv_row rows), UV at pitch*uv_row
	uint64_t size;              // bytes of `out` the picture occupies (both planes, whole tile rows)
	int cap_w, cap_h;           // sizes the buffers were made for
	uint64_t submits, fails;
} XejCtx;

// Decodes into ctx->out as Tile4 NV12 (out_w x out_h, MCU-aligned; the visible part is width x height).
// 0 ok; <0 failure (why): the caller falls back to software.
int xej_decode(XejDev *d, XejCtx *c, const XejPic *p, const uint8_t *j, size_t n, int64_t timeout_ns, char *why, size_t whyn);
void xej_ctx_free(XejDev *d, XejCtx *c);
// ctx->out holds NV12 in Tile4 (pitch c->pitch, UV plane at row c->uv_row). Copies the visible w x h to linear
// planes. `src` is ctx->out.map or a cached copy of it.
void xej_detile_nv12(const XejCtx *c, const uint8_t *src, uint8_t *y, size_t ypitch, uint8_t *uv, size_t uvpitch, int w, int h);
// one Tile4 plane (pitch a multiple of 128) to linear
void xej_detile_plane(const uint8_t *src, uint32_t pitch, uint8_t *dst, size_t dpitch, uint32_t w, uint32_t h);
#endif
