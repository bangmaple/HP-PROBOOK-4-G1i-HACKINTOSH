// SPDX-License-Identifier: MIT
// xem2_mpeg2.h: MPEG-2 video (Main/Simple profile, 4:2:0, 8-bit, VLD) on the media GT's MFX decoder (Arc 140T,
// Xe_LPM+ media 13.x). Command sequence and field layouts follow intel/media-driver (MIT): Mpeg2DecodePicPkt /
// Mpeg2DecodeSlcPkt (media_softlet/agnostic/common/codec/hal/dec/mpeg2/packet), DdiDecodeMpeg2 (slice/picture
// parameter derivation), mhw_vdbox_mfx_impl.h + mhw_vdbox_mfx_hwcmd_xe_lpm_plus.h; the MFX prologue and Tile4 output
// are the ones proven for JPEG on this GPU (xej_jpeg.c).
//
// STATUS: written and compiled offline only; never submitted to the GPU (no live GPU work allowed until the
// idr-fixed XeGfx core is installed). See tests/run-after-fixed-core.sh.
#ifndef XEM2_MPEG2_H
#define XEM2_MPEG2_H
#include <stddef.h>
#include <stdint.h>
#include "xej_drm.h"

#define XEM2_MAX_SLICES 1024

typedef struct {
	// sequence (sequence_header + sequence_extension + quant matrices in force)
	int have_seq;
	int width, height;              // horizontal_size / vertical_size (with extensions)
	int progressive_seq, chroma_format, profile_level;
	int matrix;                     // sequence_display_extension matrix_coefficients (0: not given)
	uint8_t intra_q[64], nonintra_q[64];  // raster order
	// picture (picture_header + picture_coding_extension)
	int type;                       // 1 I, 2 P, 3 B
	int temporal_reference;
	int f_code[2][2];
	int intra_dc_precision, picture_structure, top_field_first, frame_pred_frame_dct;
	int concealment_mv, q_scale_type, intra_vlc_format, alternate_scan, repeat_first_field, progressive_frame;
	// slices of this picture: offsets are into the sample
	int nslices;
	struct { uint32_t off, len; uint16_t mb_bitoff; uint8_t hpos, vpos, qscale; } s[XEM2_MAX_SLICES];
} Xem2Pic;

// Parses one sample: any sequence/GOP headers, then pictures. Calls `pic` for each complete picture (the sample may hold
// a frame picture or one or two field pictures). Sequence state persists in *st between calls. 0 ok, -1 why.
typedef int (*xem2_pic_fn)(void *ctx, const Xem2Pic *p, const uint8_t *data, size_t n);
int xem2_parse_sample(Xem2Pic *st, const uint8_t *data, size_t n, xem2_pic_fn pic, void *ctx, char *why, size_t whyn);

typedef struct {
	XejBo surf[3];                  // NV12 Tile4 frames: two references + one for the picture being decoded
	XejBo bits, batch, dblk_row, bsd_row;
	int fwd, bwd;                   // indices into surf of the older/newer reference, -1 none
	int cur;                        // surface of the picture being decoded (frame, or its first field)
	int field_pending;              // first field of `cur` decoded, its second field expected
	int pending_ref;                // that first field was I or P: the frame becomes a reference
	uint32_t pitch, uv_row, wmb, hmb;
	int cap_w, cap_h;
	uint64_t submits, fails;
} Xem2Ctx;

// Decodes one picture (frame or field) into ctx->surf[ctx->cur] (picks/advances references itself).
// 0 ok; -2 this picture is undecodable (missing references after a seek, damaged slices): skip it; -1 failure (why).
// *frame_done = 1 when a whole frame is now in surf[*out_idx].
int xem2_decode_picture(XejDev *d, Xem2Ctx *c, const Xem2Pic *p, const uint8_t *data, size_t n, int64_t timeout_ns,
                        int *frame_done, int *out_idx, char *why, size_t whyn);
void xem2_reset_refs(Xem2Ctx *c);
void xem2_ctx_free(XejDev *d, Xem2Ctx *c);
// Copies the visible w x h of surf[idx] (Tile4 NV12) to linear planes.
void xem2_detile_nv12(const Xem2Ctx *c, int idx, uint8_t *y, size_t ypitch, uint8_t *uv, size_t uvpitch, int w, int h);
#endif
