/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * IntelNPUPoL - proof-of-life port of the Linux ivpu boot path (37xx / MTL buttress only).
 * Function-by-function correspondence with drivers/accel/ivpu is noted in comments
 * ("ivpu: <function>") so every hardware access can be checked against upstream.
 */
#include "IntelNPUPoL.hpp"

#include <IOKit/IOPlatformExpert.h>
#include <libkern/c++/OSString.h>
#include <libkern/c++/OSNumber.h>
#include <libkern/OSAtomic.h>
#include <kern/clock.h>
#include <pexpert/pexpert.h>
#include <stdarg.h>

#include "linux/ivpu_hw_ip_reg.h"
#include "linux/ivpu_hw_btrs_reg.h"
#include "linux/vpu_boot_api.h"
#include "linux/vpu_jsm_api.h"

extern "C" {
extern const u8 npupol_fw_start[];
extern const u8 npupol_fw_end[];
}

/* ---------------- register access macros (same shape as ivpu_hw_reg_io.h) ---------------- */
#define REG_FLD(REG, FLD)                  (REG##_##FLD##_MASK)
#define REG_GET_FLD(REG, FLD, val)         FIELD_GET(REG##_##FLD##_MASK, val)
#define REG_CLR_FLD(REG, FLD, val)         ((u32)((val) & ~(REG##_##FLD##_MASK)))
#define REG_SET_FLD(REG, FLD, val)         ((u32)((val) | (REG##_##FLD##_MASK)))
#define REG_SET_FLD_NUM(REG, FLD, num, val) \
	((u32)(((val) & ~(REG##_##FLD##_MASK)) | FIELD_PREP(REG##_##FLD##_MASK, num)))
#define REG_TEST_FLD(REG, FLD, val)        ((REG##_##FLD##_MASK) == ((val) & (REG##_##FLD##_MASK)))
#define REG_TEST_FLD_NUM(REG, FLD, num, val) ((num) == FIELD_GET(REG##_##FLD##_MASK, val))
#define REGB_POLL_FLD(reg, fld, exp, tmo) \
	pollFld(false, reg, (u32)reg##_##fld##_MASK, (u32)FIELD_PREP(reg##_##fld##_MASK, exp), tmo)
#define REGV_POLL_FLD(reg, fld, exp, tmo) \
	pollFld(true, reg, (u32)reg##_##fld##_MASK, (u32)FIELD_PREP(reg##_##fld##_MASK, exp), tmo)

#define REG_IO_ERROR 0xffffffffu

/* ---------------- constants from ivpu (37xx / MTL) ---------------- */
#define MTL_CONFIG_2_TILE               0x02
#define MTL_PLL_RATIO_4_3               0x02
#define WP_CONFIG(tile, ratio)          (((tile) << 8) | (ratio))
#define BTRS_MTL_TILE_FUSE_ENABLE_BOTH  0x0
#define BTRS_MTL_TILE_SKU_BOTH          0x3630
#define PLL_EPP_DEFAULT                 0x80
#define PLL_REF_CLK_FREQ_MHZ            50
#define PLL_TIMEOUT_US                  (1500 * 1000)
#define BTRS_TIMEOUT_US                 (150 * 1000)

/* silicon timeouts (ivpu: timeouts_init) */
#define TMO_BOOT_MS        1000
#define TMO_JSM_MS         500
#define TMO_MMU_REG_US     (10 * 1000)
#define TMO_MMU_QUEUE_US   (100 * 1000)
#define TMO_PWR_ISLAND_US  (5 * 1000)

/* memory ranges (ivpu: memory_ranges_init, 37xx) */
#define RANGE_RUNTIME_START 0x84800000ULL
#define RANGE_RUNTIME_SIZE  SZ_64M
#define RANGE_GLOBAL_START  0x90000000ULL
#define RANGE_GLOBAL_SIZE   SZ_256M
#define RANGE_USER_START    0xa0000000ULL
#define RANGE_USER_SIZE     (511ULL * SZ_1M)
#define RANGE_SHAVE_START   0x180000000ULL

#define FW_FILE_IMAGE_OFFSET (VPU_FW_HEADER_SIZE + 4096)
#define FW_SHAVE_NN_MAX_SIZE (2 * SZ_1M)
#define IVPU_FW_CRITICAL_BUFFER_SIZE       SZ_512K
#define IVPU_FW_VERBOSE_BUFFER_SMALL_SIZE  SZ_1M
#define IVPU_FW_LOG_ERROR 4
#define WATCHDOG_MSS_REDIRECT 32
#define WATCHDOG_NCE_REDIRECT 33

/* IPC (ivpu_ipc.h) */
#define IVPU_IPC_CHAN_BOOT_MSG      0x3ff
#define IVPU_IPC_BOOT_MSG_DATA_ADDR 0x424f4f54
#define IVPU_IPC_HDR_FREE           0
#define IVPU_IPC_HDR_ALLOCATED      1

struct __attribute__((packed, aligned(64))) NpuIpcHdr {
	u32 data_addr;
	u32 data_size;
	u16 channel;
	u8 src_node;
	u8 dst_node;
	u8 status;
};
struct NpuIpcTxBuf {
	NpuIpcHdr ipc;
	struct vpu_jsm_msg jsm;
};
static_assert(sizeof(NpuIpcHdr) == 64, "ipc hdr");

/* ---------------- MMU definitions (ivpu_mmu.c) ---------------- */
#define IVPU_MMU_REG_IDR0           0x00200000u
#define IVPU_MMU_REG_IDR1           0x00200004u
#define IVPU_MMU_REG_IDR3           0x0020000cu
#define IVPU_MMU_REG_IDR5           0x00200014u
#define IVPU_MMU_REG_CR0            0x00200020u
#define IVPU_MMU_REG_CR0ACK         0x00200024u
#define IVPU_MMU_REG_CR0ACK_VAL_MASK GENMASK(31, 0)
#define IVPU_MMU_REG_CR0_ATSCHK_MASK BIT(4)
#define IVPU_MMU_REG_CR0_CMDQEN_MASK BIT(3)
#define IVPU_MMU_REG_CR0_EVTQEN_MASK BIT(2)
#define IVPU_MMU_REG_CR0_SMMUEN_MASK BIT(0)
#define IVPU_MMU_REG_CR1            0x00200028u
#define IVPU_MMU_REG_IRQ_CTRL       0x00200050u
#define IVPU_MMU_REG_IRQ_CTRLACK    0x00200054u
#define IVPU_MMU_REG_IRQ_CTRLACK_VAL_MASK GENMASK(31, 0)
#define IVPU_MMU_REG_GERROR         0x00200060u
#define IVPU_MMU_REG_STRTAB_BASE    0x00200080u
#define IVPU_MMU_REG_STRTAB_BASE_CFG 0x00200088u
#define IVPU_MMU_REG_CMDQ_BASE      0x00200090u
#define IVPU_MMU_REG_CMDQ_PROD      0x00200098u
#define IVPU_MMU_REG_CMDQ_CONS      0x0020009cu
#define IVPU_MMU_REG_CMDQ_CONS_VAL_MASK GENMASK(23, 0)
#define IVPU_MMU_REG_CMDQ_CONS_ERR_MASK GENMASK(30, 24)
#define IVPU_MMU_REG_EVTQ_BASE      0x002000a0u
#define IVPU_MMU_REG_EVTQ_PROD_SEC  (0x002000a8u + 0x10000u)
#define IVPU_MMU_REG_EVTQ_CONS_SEC  (0x002000acu + 0x10000u)

#define IVPU_MMU_IDR0_REF 0x080f3e0f
#define IVPU_MMU_IDR1_REF 0x0e739d18
#define IVPU_MMU_IDR3_REF 0x0000003c
#define IVPU_MMU_IDR5_REF 0x00040070

#define IVPU_MMU_CDTAB_ENT_SIZE       64
#define IVPU_MMU_CDTAB_ENT_COUNT_LOG2 8
#define IVPU_MMU_CDTAB_ENT_COUNT      (1u << IVPU_MMU_CDTAB_ENT_COUNT_LOG2)
#define IVPU_MMU_STRTAB_ENT_SIZE      64
#define IVPU_MMU_STRTAB_ENT_COUNT     4
#define IVPU_MMU_STRTAB_CFG_LOG2SIZE  2
#define IVPU_MMU_Q_COUNT_LOG2         4
#define IVPU_MMU_Q_COUNT              (1u << IVPU_MMU_Q_COUNT_LOG2)
#define IVPU_MMU_Q_WRAP_MASK          GENMASK(IVPU_MMU_Q_COUNT_LOG2, 0)
#define IVPU_MMU_Q_IDX(v)             ((v) & (IVPU_MMU_Q_COUNT - 1))
#define IVPU_MMU_Q_WRP(v)             ((v) & IVPU_MMU_Q_COUNT)
#define IVPU_MMU_CMDQ_CMD_SIZE        16
#define IVPU_MMU_CMDQ_SIZE            (IVPU_MMU_Q_COUNT * IVPU_MMU_CMDQ_CMD_SIZE)
#define IVPU_MMU_EVTQ_CMD_SIZE        32
#define IVPU_MMU_EVTQ_SIZE            (IVPU_MMU_Q_COUNT * IVPU_MMU_EVTQ_CMD_SIZE)

#define IVPU_MMU_CMD_OPCODE       GENMASK(7, 0)
#define IVPU_MMU_CMD_CFGI_1_RANGE GENMASK(4, 0)
#define IVPU_MMU_CMD_TLBI_0_ASID  GENMASK_ULL(63, 48)
#define CMD_CFGI_ALL      0x4
#define CMD_TLBI_NH_ASID  0x11
#define CMD_TLBI_NSNH_ALL 0x30
#define CMD_SYNC          0x46

#define IVPU_MMU_Q_BASE_RWA            BIT_ULL(62)
#define IVPU_MMU_Q_BASE_ADDR_MASK      GENMASK_ULL(51, 5)
#define IVPU_MMU_STRTAB_BASE_RA        BIT_ULL(62)
#define IVPU_MMU_STRTAB_BASE_ADDR_MASK GENMASK_ULL(51, 6)
#define IVPU_MMU_IRQ_EVTQ_EN   BIT(2)
#define IVPU_MMU_IRQ_GERROR_EN BIT(0)
#define IVPU_MMU_CR1_TABLE_SH GENMASK(11, 10)
#define IVPU_MMU_CR1_TABLE_OC GENMASK(9, 8)
#define IVPU_MMU_CR1_TABLE_IC GENMASK(7, 6)
#define IVPU_MMU_CR1_QUEUE_SH GENMASK(5, 4)
#define IVPU_MMU_CR1_QUEUE_OC GENMASK(3, 2)
#define IVPU_MMU_CR1_QUEUE_IC GENMASK(1, 0)
#define IVPU_MMU_CACHE_NC 0
#define IVPU_MMU_CACHE_WB 1
#define IVPU_MMU_SH_NSH   0
#define IVPU_MMU_SH_ISH   3

#define IVPU_MMU_CD_0_TCR_T0SZ  GENMASK_ULL(5, 0)
#define IVPU_MMU_CD_0_TCR_TG0   GENMASK_ULL(7, 6)
#define IVPU_MMU_CD_0_TCR_IRGN0 GENMASK_ULL(9, 8)
#define IVPU_MMU_CD_0_TCR_ORGN0 GENMASK_ULL(11, 10)
#define IVPU_MMU_CD_0_TCR_SH0   GENMASK_ULL(13, 12)
#define IVPU_MMU_CD_0_TCR_EPD1  BIT_ULL(30)
#define IVPU_MMU_CD_0_V         BIT_ULL(31)
#define IVPU_MMU_CD_0_TCR_IPS   GENMASK_ULL(34, 32)
#define IVPU_MMU_CD_0_AA64      BIT_ULL(41)
#define IVPU_MMU_CD_0_R         BIT_ULL(45)
#define IVPU_MMU_CD_0_A         BIT_ULL(46)
#define IVPU_MMU_CD_0_ASET      BIT_ULL(47)
#define IVPU_MMU_CD_0_ASID      GENMASK_ULL(63, 48)
#define IVPU_MMU_T0SZ_48BIT     16
#define IVPU_MMU_IPS_48BIT      5
#define IVPU_MMU_CD_1_TTB0_MASK GENMASK_ULL(51, 4)

#define IVPU_MMU_STE_0_S1CDMAX       GENMASK_ULL(63, 59)
#define IVPU_MMU_STE_0_S1FMT         GENMASK_ULL(5, 4)
#define IVPU_MMU_STE_0_S1FMT_LINEAR  0
#define IVPU_MMU_STE_0_CFG_S1_TRANS  5
#define IVPU_MMU_STE_0_CFG           GENMASK_ULL(3, 1)
#define IVPU_MMU_STE_0_S1CTXPTR_MASK GENMASK_ULL(51, 6)
#define IVPU_MMU_STE_0_V             BIT_ULL(0)
#define IVPU_MMU_STE_1_STRW_NSEL1    0ul
#define IVPU_MMU_STE_1_CONT          GENMASK_ULL(16, 13)
#define IVPU_MMU_STE_1_STRW          GENMASK_ULL(31, 30)
#define IVPU_MMU_STE_1_PRIVCFG       GENMASK_ULL(49, 48)
#define IVPU_MMU_STE_1_PRIVCFG_UNPRIV 2ul
#define IVPU_MMU_STE_1_INSTCFG       GENMASK_ULL(51, 50)
#define IVPU_MMU_STE_1_INSTCFG_DATA  2ul
#define IVPU_MMU_STE_1_MEV           BIT_ULL(19)
#define IVPU_MMU_STE_1_S1STALLD      BIT_ULL(27)
#define IVPU_MMU_STE_1_S1C_CACHE_NC  0ul
#define IVPU_MMU_STE_1_S1CIR         GENMASK_ULL(3, 2)
#define IVPU_MMU_STE_1_S1COR         GENMASK_ULL(5, 4)
#define IVPU_MMU_STE_1_S1CSH         GENMASK_ULL(7, 6)
#define IVPU_MMU_STE_1_S1DSS         GENMASK_ULL(1, 0)
#define IVPU_MMU_STE_1_S1DSS_TERMINATE 0x0

/* page tables (ivpu_mmu_context.c) */
#define IVPU_MMU_PGD_INDEX_MASK GENMASK_ULL(47, 39)
#define IVPU_MMU_PUD_INDEX_MASK GENMASK_ULL(38, 30)
#define IVPU_MMU_PMD_INDEX_MASK GENMASK_ULL(29, 21)
#define IVPU_MMU_PTE_INDEX_MASK GENMASK_ULL(20, 12)
#define IVPU_MMU_ENTRY_FLAG_NG           BIT_ULL(11)
#define IVPU_MMU_ENTRY_FLAG_AF           BIT_ULL(10)
#define IVPU_MMU_ENTRY_FLAG_USER         BIT_ULL(6)
#define IVPU_MMU_ENTRY_FLAG_LLC_COHERENT BIT_ULL(2)
#define IVPU_MMU_ENTRY_FLAG_TYPE_PAGE    BIT_ULL(1)
#define IVPU_MMU_ENTRY_FLAG_VALID        BIT_ULL(0)
#define IVPU_MMU_ENTRY_VALID  (IVPU_MMU_ENTRY_FLAG_TYPE_PAGE | IVPU_MMU_ENTRY_FLAG_VALID)
#define IVPU_MMU_ENTRY_MAPPED (IVPU_MMU_ENTRY_FLAG_AF | IVPU_MMU_ENTRY_FLAG_USER | \
                               IVPU_MMU_ENTRY_FLAG_NG | IVPU_MMU_ENTRY_VALID)
#define NPU_DMA_MASK ((1ULL << 38) - 1) /* 37xx: dma_bits = 38 */

#define IVPU_GLOBAL_CONTEXT_MMU_SSID   0
#define IVPU_RESERVED_CONTEXT_MMU_SSID 1

OSDefineMetaClassAndStructors(IntelNPUPoL, IOService)

static IOPMPowerState gPowerStates[2] = {
	{ kIOPMPowerStateVersion1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0 },
	{ kIOPMPowerStateVersion1, kIOPMPowerOn | kIOPMDeviceUsable, kIOPMPowerOn, kIOPMPowerOn,
	  0, 0, 0, 0, 0, 0, 0, 0 },
};

/* ======================================================================================= */
/* logging / properties                                                                    */
/* ======================================================================================= */

void IntelNPUPoL::logf(const char *fmt, ...)
{
	char buf[200];
	va_list ap;
	va_start(ap, fmt);
	vsnprintf(buf, sizeof(buf), fmt, ap);
	va_end(ap);
	IOLog("NPUPoL: %s\n", buf);
	/*
	 * fLog is private and never published. The registry gets a fresh snapshot each time:
	 * a collection passed to setProperty() must never be mutated afterwards (0.1.0 panicked
	 * with "Trying to change a collection in the registry").
	 */
	if (fLog && fLog->getCount() < 96) {
		OSString *s = OSString::withCString(buf);
		if (s) {
			fLog->setObject(s);
			s->release();
		}
		OSArray *snap = OSArray::withArray(fLog);
		if (snap) {
			setProperty("NPU-Log", snap);
			snap->release();
		}
	}
}

void IntelNPUPoL::setStep(const char *step)
{
	setProperty("NPU-Step", step);
}

void IntelNPUPoL::setNum(const char *key, u64 v, int bits)
{
	setProperty(key, v, bits);
}

/* ======================================================================================= */
/* MMIO                                                                                    */
/* ======================================================================================= */

u32 IntelNPUPoL::rv32(u32 off)
{
	if (!fRegv || (u64)off + 4 > fRegvLen) return REG_IO_ERROR;
	return *(volatile u32 *)(fRegv + off);
}
u64 IntelNPUPoL::rv64(u32 off)
{
	if (!fRegv || (u64)off + 8 > fRegvLen) return ~0ULL;
	return *(volatile u64 *)(fRegv + off);
}
void IntelNPUPoL::wv32(u32 off, u32 v)
{
	if (!fRegv || (u64)off + 4 > fRegvLen) return;
	*(volatile u32 *)(fRegv + off) = v;
}
void IntelNPUPoL::wv64(u32 off, u64 v)
{
	if (!fRegv || (u64)off + 8 > fRegvLen) return;
	*(volatile u64 *)(fRegv + off) = v;
}
u32 IntelNPUPoL::rb32(u32 off)
{
	if (!fRegb || (u64)off + 4 > fRegbLen) return REG_IO_ERROR;
	return *(volatile u32 *)(fRegb + off);
}
u64 IntelNPUPoL::rb64(u32 off)
{
	if (!fRegb || (u64)off + 8 > fRegbLen) return ~0ULL;
	return *(volatile u64 *)(fRegb + off);
}
void IntelNPUPoL::wb32(u32 off, u32 v)
{
	if (!fRegb || (u64)off + 4 > fRegbLen) return;
	*(volatile u32 *)(fRegb + off) = v;
}

/* ivpu: ivpu_hw_reg_poll_fld (read_poll_timeout, 50 us step) */
int IntelNPUPoL::pollFld(bool regv, u32 off, u32 mask, u32 exp, u32 timeoutUs)
{
	u64 deadline;
	clock_interval_to_deadline(timeoutUs, kMicrosecondScale, &deadline);
	for (;;) {
		u32 v = regv ? rv32(off) : rb32(off);
		if ((v & mask) == exp) {
			fLastPollVal = v;
			return 0;
		}
		if (mach_absolute_time() > deadline) {
			v = regv ? rv32(off) : rb32(off);
			fLastPollVal = v;
			return ((v & mask) == exp) ? 0 : -1;
		}
		IODelay(50);
	}
}

/* ======================================================================================= */
/* DMA memory                                                                              */
/* ======================================================================================= */

void IntelNPUPoL::cacheFlush(const void *p, u64 len)
{
	const u8 *a = (const u8 *)((uintptr_t)p & ~63ULL);
	const u8 *e = (const u8 *)p + len;
	__asm__ volatile("mfence" ::: "memory");
	for (; a < e; a += 64)
		__asm__ volatile("clflush (%0)" ::"r"(a) : "memory");
	__asm__ volatile("mfence" ::: "memory");
}

bool IntelNPUPoL::dmaAlloc(NpuDmaBuf *b, u64 size, bool contiguous)
{
	*b = NpuDmaBuf{};
	size = (size + PAGE_SIZE - 1) & ~(u64)(PAGE_SIZE - 1);
	IOOptionBits opt = kIODirectionInOut;
	if (contiguous)
		opt |= kIOMemoryPhysicallyContiguous;
	/* Contiguous: 38-bit physical mask, page aligned. Scattered: plain wired kernel memory,
	 * every segment is checked against the 38-bit NPU DMA limit below. */
	if (contiguous)
		b->md = IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task, opt, size,
		                                                         NPU_DMA_MASK & ~(u64)(PAGE_SIZE - 1));
	else
		b->md = IOBufferMemoryDescriptor::inTaskWithOptions(kernel_task, opt, size, PAGE_SIZE);
	if (!b->md)
		return false;
	if (b->md->prepare() != kIOReturnSuccess) {
		b->md->release();
		b->md = nullptr;
		return false;
	}
	b->dma = IODMACommand::withSpecification(kIODMACommandOutputHost64, 64, 0,
	                                         IODMACommand::kMapped, 0, 1);
	if (!b->dma || b->dma->setMemoryDescriptor(b->md, true) != kIOReturnSuccess) {
		dmaFree(b);
		return false;
	}
	b->va = (u8 *)b->md->getBytesNoCopy();
	b->size = size;
	bzero(b->va, size);
	cacheFlush(b->va, size);
	/* Verify every segment is DMA-addressable by the 38-bit NPU. */
	for (u64 off = 0; off < size;) {
		u64 ph, len;
		if (!dmaPhys(b, off, &ph, &len) || ph + len - 1 > NPU_DMA_MASK) {
			dmaFree(b);
			return false;
		}
		off += len;
	}
	return true;
}

void IntelNPUPoL::dmaFree(NpuDmaBuf *b)
{
	if (b->dma) {
		b->dma->clearMemoryDescriptor(true);
		b->dma->release();
	}
	if (b->md) {
		b->md->complete();
		b->md->release();
	}
	*b = NpuDmaBuf{};
}

bool IntelNPUPoL::dmaPhys(NpuDmaBuf *b, u64 offset, u64 *phys, u64 *len)
{
	IODMACommand::Segment64 seg;
	UInt64 off = offset;
	UInt32 n = 1;
	if (!b->dma || b->dma->gen64IOVMSegments(&off, &seg, &n) != kIOReturnSuccess || n != 1)
		return false;
	*phys = seg.fIOVMAddr;
	*len = seg.fLength;
	return true;
}

/* ======================================================================================= */
/* HW: buttress (MTL) + IP (37xx)                                                          */
/* ======================================================================================= */

/* ivpu: ivpu_hw_init -> freq_ratios_init_mtl, info_init_mtl, platform_init */
int IntelNPUPoL::hwInit()
{
	u32 fmin = rb32(VPU_HW_BTRS_MTL_FMIN_FUSE);
	u32 fmax = rb32(VPU_HW_BTRS_MTL_FMAX_FUSE);
	if (fmin == REG_IO_ERROR || fmax == REG_IO_ERROR) {
		logf("buttress reads all-ones (device off or BAR4 wrong)");
		return -1;
	}
	fMinRatio = (u8)REG_GET_FLD(VPU_HW_BTRS_MTL_FMIN_FUSE, MIN_RATIO, fmin);
	fPnRatio = (u8)REG_GET_FLD(VPU_HW_BTRS_MTL_FMIN_FUSE, PN_RATIO, fmin);
	fMaxRatio = (u8)REG_GET_FLD(VPU_HW_BTRS_MTL_FMAX_FUSE, MAX_RATIO, fmax);
	if (fPnRatio < fMinRatio) fPnRatio = fMinRatio;
	if (fPnRatio > fMaxRatio) fPnRatio = fMaxRatio;
	fTileFuse = BTRS_MTL_TILE_FUSE_ENABLE_BOTH;
	fSku = BTRS_MTL_TILE_SKU_BOTH;
	fWpConfig = WP_CONFIG(MTL_CONFIG_2_TILE, MTL_PLL_RATIO_4_3);

	u32 st = rb32(VPU_HW_BTRS_LNL_VPU_STATUS);
	u32 platform = (u32)REG_GET_FLD(VPU_HW_BTRS_LNL_VPU_STATUS, PLATFORM, st);
	setNum("NPU-PllMinRatio", fMinRatio, 8);
	setNum("NPU-PllPnRatio", fPnRatio, 8);
	setNum("NPU-PllMaxRatio", fMaxRatio, 8);
	setNum("NPU-Platform", platform, 32);
	setNum("NPU-BtrsVpuStatusAtStart", rb32(VPU_HW_BTRS_MTL_VPU_STATUS), 32);
	setNum("NPU-BtrsD0i3AtStart", rb32(VPU_HW_BTRS_MTL_VPU_D0I3_CONTROL), 32);
	logf("fuses: min %u pn %u max %u (max %u MHz), platform %u", fMinRatio, fPnRatio, fMaxRatio,
	     (fMaxRatio * PLL_REF_CLK_FREQ_MHZ * 2) / 3, platform);
	if (platform != 0)
		logf("warning: platform type %u is not SILICON(0)", platform);
	if (fMaxRatio == 0) {
		logf("max PLL ratio fuse is 0: refusing");
		return -1;
	}
	return 0;
}

/* ivpu: ivpu_hw_btrs_wp_drive (MTL) */
int IntelNPUPoL::wpDrive(bool enable)
{
	u16 target = enable ? fPnRatio : 0;
	u16 cfg = enable ? fWpConfig : 0;
	u32 val;

	if (REGB_POLL_FLD(VPU_HW_BTRS_MTL_WP_REQ_CMD, SEND, 0, PLL_TIMEOUT_US)) {
		logf("wp: sync before request timed out (0x%x)", fLastPollVal);
		return -1;
	}
	val = rb32(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD0);
	val = REG_SET_FLD_NUM(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD0, MIN_RATIO, fMinRatio, val);
	val = REG_SET_FLD_NUM(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD0, MAX_RATIO, fMaxRatio, val);
	wb32(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD0, val);

	val = rb32(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD1);
	val = REG_SET_FLD_NUM(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD1, TARGET_RATIO, target, val);
	val = REG_SET_FLD_NUM(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD1, EPP, PLL_EPP_DEFAULT, val);
	wb32(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD1, val);

	val = rb32(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD2);
	val = REG_SET_FLD_NUM(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD2, CONFIG, cfg, val);
	wb32(VPU_HW_BTRS_MTL_WP_REQ_PAYLOAD2, val);

	val = rb32(VPU_HW_BTRS_MTL_WP_REQ_CMD);
	val = REG_SET_FLD(VPU_HW_BTRS_MTL_WP_REQ_CMD, SEND, val);
	wb32(VPU_HW_BTRS_MTL_WP_REQ_CMD, val);

	if (REGB_POLL_FLD(VPU_HW_BTRS_MTL_WP_REQ_CMD, SEND, 0, PLL_TIMEOUT_US)) {
		logf("wp: sync after request timed out (0x%x)", fLastPollVal);
		return -1;
	}
	if (REGB_POLL_FLD(VPU_HW_BTRS_MTL_PLL_STATUS, LOCK, enable ? 1 : 0, PLL_TIMEOUT_US)) {
		logf("wp: PLL lock=%d timed out (0x%x)", enable, fLastPollVal);
		return -1;
	}
	if (REGB_POLL_FLD(VPU_HW_BTRS_MTL_VPU_STATUS, READY, enable ? 1 : 0, PLL_TIMEOUT_US)) {
		logf("wp: VPU ready=%d timed out (0x%x)", enable, fLastPollVal);
		return -1;
	}
	return 0;
}

/* ivpu: d0i3_drive_mtl */
int IntelNPUPoL::d0i3Drive(bool enable)
{
	u32 val;
	if (REGB_POLL_FLD(VPU_HW_BTRS_MTL_VPU_D0I3_CONTROL, INPROGRESS, 0, BTRS_TIMEOUT_US)) {
		logf("d0i3: sync before %s timed out", enable ? "enable" : "disable");
		return -1;
	}
	val = rb32(VPU_HW_BTRS_MTL_VPU_D0I3_CONTROL);
	if (enable)
		val = REG_SET_FLD(VPU_HW_BTRS_MTL_VPU_D0I3_CONTROL, I3, val);
	else
		val = REG_CLR_FLD(VPU_HW_BTRS_MTL_VPU_D0I3_CONTROL, I3, val);
	wb32(VPU_HW_BTRS_MTL_VPU_D0I3_CONTROL, val);
	int ret = REGB_POLL_FLD(VPU_HW_BTRS_MTL_VPU_D0I3_CONTROL, INPROGRESS, 0, BTRS_TIMEOUT_US);
	if (ret)
		logf("d0i3: sync after %s timed out", enable ? "enable" : "disable");
	if (enable)
		IODelay(5);
	return ret;
}

/* ivpu: ivpu_hw_ip_host_ss_configure (37xx) */
int IntelNPUPoL::hostSsConfigure()
{
	if (REGV_POLL_FLD(VPU_37XX_HOST_SS_CPR_RST_CLR, AON, 0, 100)) {
		logf("timed out waiting for NPU IP bar");
		return -1;
	}
	u32 val = 0;
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_RST_CLR, TOP_NOC, val);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_RST_CLR, DSS_MAS, val);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_RST_CLR, MSS_MAS, val);
	wv32(VPU_37XX_HOST_SS_CPR_RST_CLR, val);

	val = rv32(VPU_37XX_HOST_SS_NOC_QREQN);
	if (!REG_TEST_FLD_NUM(VPU_37XX_HOST_SS_NOC_QREQN, TOP_SOCMMIO, 0, val)) {
		logf("host ss qreqn check failed 0x%x", val);
		return -1;
	}
	val = rv32(VPU_37XX_HOST_SS_NOC_QACCEPTN);
	if (!REG_TEST_FLD_NUM(VPU_37XX_HOST_SS_NOC_QACCEPTN, TOP_SOCMMIO, 0, val)) {
		logf("host ss qacceptn check failed 0x%x", val);
		return -1;
	}
	val = rv32(VPU_37XX_HOST_SS_NOC_QDENY);
	if (!REG_TEST_FLD_NUM(VPU_37XX_HOST_SS_NOC_QDENY, TOP_SOCMMIO, 0, val)) {
		logf("host ss qdeny check failed 0x%x", val);
		return -1;
	}
	return 0;
}

/* ivpu: idle_gen_drive */
void IntelNPUPoL::idleGenDrive(bool enable)
{
	u32 val = rv32(VPU_37XX_HOST_SS_AON_VPU_IDLE_GEN);
	if (enable)
		val = REG_SET_FLD(VPU_37XX_HOST_SS_AON_VPU_IDLE_GEN, EN, val);
	else
		val = REG_CLR_FLD(VPU_37XX_HOST_SS_AON_VPU_IDLE_GEN, EN, val);
	wv32(VPU_37XX_HOST_SS_AON_VPU_IDLE_GEN, val);
}

/* ivpu: ivpu_hw_ip_pwr_domain_enable (37xx) */
int IntelNPUPoL::pwrDomainEnable()
{
	u32 val;
	/* pwr_island_enable: trickle, 500 ns, island */
	val = rv32(VPU_37XX_HOST_SS_AON_PWR_ISLAND_TRICKLE_EN0);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_AON_PWR_ISLAND_TRICKLE_EN0, MSS_CPU, val);
	wv32(VPU_37XX_HOST_SS_AON_PWR_ISLAND_TRICKLE_EN0, val);
	IODelay(1);
	val = rv32(VPU_37XX_HOST_SS_AON_PWR_ISLAND_EN0);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_AON_PWR_ISLAND_EN0, MSS_CPU, val);
	wv32(VPU_37XX_HOST_SS_AON_PWR_ISLAND_EN0, val);

	if (REGV_POLL_FLD(VPU_37XX_HOST_SS_AON_PWR_ISLAND_STATUS0, MSS_CPU, 1, TMO_PWR_ISLAND_US)) {
		logf("timed out waiting for power island status");
		return -1;
	}
	val = rv32(VPU_37XX_TOP_NOC_QREQN);
	if (!REG_TEST_FLD_NUM(VPU_37XX_TOP_NOC_QREQN, CPU_CTRL, 0, val) ||
	    !REG_TEST_FLD_NUM(VPU_37XX_TOP_NOC_QREQN, HOSTIF_L2CACHE, 0, val)) {
		logf("top noc qreqn check failed 0x%x", val);
		return -1;
	}
	/* host_ss_clk_drive_37xx(true) */
	val = rv32(VPU_37XX_HOST_SS_CPR_CLK_SET);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_CLK_SET, TOP_NOC, val);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_CLK_SET, DSS_MAS, val);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_CLK_SET, MSS_MAS, val);
	wv32(VPU_37XX_HOST_SS_CPR_CLK_SET, val);
	/* pwr_island_isolation_drive(false) */
	val = rv32(VPU_37XX_HOST_SS_AON_PWR_ISO_EN0);
	val = REG_CLR_FLD(VPU_37XX_HOST_SS_AON_PWR_ISO_EN0, MSS_CPU, val);
	wv32(VPU_37XX_HOST_SS_AON_PWR_ISO_EN0, val);
	/* host_ss_rst_drive_37xx(true) */
	val = rv32(VPU_37XX_HOST_SS_CPR_RST_SET);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_RST_SET, TOP_NOC, val);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_RST_SET, DSS_MAS, val);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_CPR_RST_SET, MSS_MAS, val);
	wv32(VPU_37XX_HOST_SS_CPR_RST_SET, val);
	/* dpu_active_drive_37xx(true) */
	val = rv32(VPU_37XX_HOST_SS_AON_DPU_ACTIVE);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_AON_DPU_ACTIVE, DPU_ACTIVE, val);
	wv32(VPU_37XX_HOST_SS_AON_DPU_ACTIVE, val);
	return 0;
}

/* ivpu: host_ss_axi_drive(true) */
int IntelNPUPoL::hostSsAxiEnable()
{
	u32 val = rv32(VPU_37XX_HOST_SS_NOC_QREQN);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_NOC_QREQN, TOP_SOCMMIO, val);
	wv32(VPU_37XX_HOST_SS_NOC_QREQN, val);
	val = rv32(VPU_37XX_HOST_SS_NOC_QACCEPTN);
	if (!REG_TEST_FLD_NUM(VPU_37XX_HOST_SS_NOC_QACCEPTN, TOP_SOCMMIO, 1, val)) {
		logf("host ss noc qacceptn != 1 (0x%x)", val);
		return -1;
	}
	val = rv32(VPU_37XX_HOST_SS_NOC_QDENY);
	if (!REG_TEST_FLD_NUM(VPU_37XX_HOST_SS_NOC_QDENY, TOP_SOCMMIO, 0, val)) {
		logf("host ss noc qdeny != 0 (0x%x)", val);
		return -1;
	}
	return 0;
}

/* ivpu: top_noc_drive(true) (37xx) */
int IntelNPUPoL::topNocEnable()
{
	u32 val = rv32(VPU_37XX_TOP_NOC_QREQN);
	val = REG_SET_FLD(VPU_37XX_TOP_NOC_QREQN, CPU_CTRL, val);
	val = REG_SET_FLD(VPU_37XX_TOP_NOC_QREQN, HOSTIF_L2CACHE, val);
	wv32(VPU_37XX_TOP_NOC_QREQN, val);
	val = rv32(VPU_37XX_TOP_NOC_QACCEPTN);
	if (!REG_TEST_FLD_NUM(VPU_37XX_TOP_NOC_QACCEPTN, CPU_CTRL, 1, val) ||
	    !REG_TEST_FLD_NUM(VPU_37XX_TOP_NOC_QACCEPTN, HOSTIF_L2CACHE, 1, val)) {
		logf("top noc qacceptn != 1 (0x%x)", val);
		return -1;
	}
	val = rv32(VPU_37XX_TOP_NOC_QDENY);
	if (!REG_TEST_FLD_NUM(VPU_37XX_TOP_NOC_QDENY, CPU_CTRL, 0, val) ||
	    !REG_TEST_FLD_NUM(VPU_37XX_TOP_NOC_QDENY, HOSTIF_L2CACHE, 0, val)) {
		logf("top noc qdeny != 0 (0x%x)", val);
		return -1;
	}
	return 0;
}

/* ivpu: ivpu_hw_power_up */
int IntelNPUPoL::powerUp()
{
	/* WA wp0_during_power_up (37xx) */
	if (wpDrive(false))
		logf("warning: workpoint 0 request failed (continuing, as Linux does)");
	if (d0i3Drive(false))
		logf("warning: D0i3 disable failed (continuing, as Linux does)");
	fPowered = true; /* from here on, teardown must power down */
	if (wpDrive(true)) {
		logf("failed to enable workpoint");
		return -1;
	}
	setNum("NPU-PllCurrentRatio", rb32(VPU_HW_BTRS_MTL_CURRENT_PLL) & 0xffff, 32);
	if (hostSsConfigure())
		return -1;
	idleGenDrive(false);
	if (pwrDomainEnable())
		return -1;
	if (hostSsAxiEnable())
		return -1;
	if (topNocEnable())
		return -1;
	return 0;
}

/* ivpu: ip_reset_mtl */
int IntelNPUPoL::ipReset()
{
	if (REGB_POLL_FLD(VPU_HW_BTRS_MTL_VPU_IP_RESET, TRIGGER, 0, BTRS_TIMEOUT_US)) {
		logf("ip reset: TRIGGER busy");
		return -1;
	}
	u32 val = rb32(VPU_HW_BTRS_MTL_VPU_IP_RESET);
	val = REG_SET_FLD(VPU_HW_BTRS_MTL_VPU_IP_RESET, TRIGGER, val);
	wb32(VPU_HW_BTRS_MTL_VPU_IP_RESET, val);
	if (REGB_POLL_FLD(VPU_HW_BTRS_MTL_VPU_IP_RESET, TRIGGER, 0, BTRS_TIMEOUT_US)) {
		logf("ip reset: completion timed out");
		return -1;
	}
	return 0;
}

/* ivpu: ivpu_hw_power_down */
int IntelNPUPoL::powerDown()
{
	int ret = 0;
	u32 st = rb32(VPU_HW_BTRS_MTL_VPU_STATUS);
	if (!(REG_TEST_FLD(VPU_HW_BTRS_MTL_VPU_STATUS, READY, st) &&
	      REG_TEST_FLD(VPU_HW_BTRS_MTL_VPU_STATUS, IDLE, st)))
		logf("NPU not idle during power down (status 0x%x)", st);
	if (ipReset()) ret = -1;
	if (wpDrive(false)) ret = -1;
	if (d0i3Drive(true)) ret = -1;
	return ret;
}

/* ivpu: ivpu_hw_ip_snoop_disable_37xx */
void IntelNPUPoL::snoopDisable()
{
	u32 val = rv32(VPU_37XX_HOST_IF_TCU_PTW_OVERRIDES);
	val = REG_SET_FLD(VPU_37XX_HOST_IF_TCU_PTW_OVERRIDES, NOSNOOP_OVERRIDE_EN, val);
	val = REG_CLR_FLD(VPU_37XX_HOST_IF_TCU_PTW_OVERRIDES, AW_NOSNOOP_OVERRIDE, val);
	if (fSnoop)
		val = REG_CLR_FLD(VPU_37XX_HOST_IF_TCU_PTW_OVERRIDES, AR_NOSNOOP_OVERRIDE, val);
	else
		val = REG_SET_FLD(VPU_37XX_HOST_IF_TCU_PTW_OVERRIDES, AR_NOSNOOP_OVERRIDE, val);
	wv32(VPU_37XX_HOST_IF_TCU_PTW_OVERRIDES, val);
}

/* ivpu: ivpu_hw_ip_tbu_mmu_enable_37xx */
void IntelNPUPoL::tbuMmuEnable()
{
	u32 val = rv32(VPU_37XX_HOST_IF_TBU_MMUSSIDV);
	val = REG_SET_FLD(VPU_37XX_HOST_IF_TBU_MMUSSIDV, TBU0_AWMMUSSIDV, val);
	val = REG_SET_FLD(VPU_37XX_HOST_IF_TBU_MMUSSIDV, TBU0_ARMMUSSIDV, val);
	val = REG_SET_FLD(VPU_37XX_HOST_IF_TBU_MMUSSIDV, TBU2_AWMMUSSIDV, val);
	val = REG_SET_FLD(VPU_37XX_HOST_IF_TBU_MMUSSIDV, TBU2_ARMMUSSIDV, val);
	wv32(VPU_37XX_HOST_IF_TBU_MMUSSIDV, val);
}

/* ivpu: soc_cpu_boot_37xx (cold boot) */
void IntelNPUPoL::socCpuBoot()
{
	u32 val = rv32(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC);
	val = REG_SET_FLD(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC, IRQI_RSTRUN0, val);
	val = REG_CLR_FLD(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC, IRQI_RSTVEC, val);
	wv32(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC, val);
	val = REG_SET_FLD(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC, IRQI_RESUME0, val);
	wv32(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC, val);
	val = REG_CLR_FLD(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC, IRQI_RESUME0, val);
	wv32(VPU_37XX_CPU_SS_MSSCPU_CPR_LEON_RT_VEC, val);
	val = (u32)(fFwEntry >> 9);
	wv32(VPU_37XX_HOST_SS_LOADING_ADDRESS_LO, val);
	val = REG_SET_FLD(VPU_37XX_HOST_SS_LOADING_ADDRESS_LO, DONE, val);
	wv32(VPU_37XX_HOST_SS_LOADING_ADDRESS_LO, val);
}

/* ======================================================================================= */
/* MMU                                                                                     */
/* ======================================================================================= */

/* ivpu: ivpu_mmu_cmdq_cmd_write */
int IntelNPUPoL::mmuCmd(u64 d0, u64 d1)
{
	if (IVPU_MMU_Q_IDX(fCmdqProd) == IVPU_MMU_Q_IDX(fCmdqCons) &&
	    IVPU_MMU_Q_WRP(fCmdqProd) != IVPU_MMU_Q_WRP(fCmdqCons)) {
		logf("mmu cmdq full");
		return -1;
	}
	u64 *q = (u64 *)fCmdq.va;
	u32 idx = IVPU_MMU_Q_IDX(fCmdqProd) * (IVPU_MMU_CMDQ_CMD_SIZE / sizeof(u64));
	q[idx] = d0;
	q[idx + 1] = d1;
	fCmdqProd = (fCmdqProd + 1) & IVPU_MMU_Q_WRAP_MASK;
	return 0;
}

/* ivpu: ivpu_mmu_cmdq_sync */
int IntelNPUPoL::mmuSync()
{
	if (mmuCmd(FIELD_PREP(IVPU_MMU_CMD_OPCODE, CMD_SYNC), 0))
		return -1;
	cacheFlush(fCmdq.va, IVPU_MMU_CMDQ_SIZE);
	wv32(IVPU_MMU_REG_CMDQ_PROD, fCmdqProd);
	if (REGV_POLL_FLD(IVPU_MMU_REG_CMDQ_CONS, VAL, fCmdqProd, TMO_MMU_QUEUE_US)) {
		u32 v = rv32(IVPU_MMU_REG_CMDQ_CONS);
		logf("mmu consumer timeout: cons 0x%x err %u gerror 0x%x", v,
		     (u32)REG_GET_FLD(IVPU_MMU_REG_CMDQ_CONS, ERR, v), rv32(IVPU_MMU_REG_GERROR));
		return -1;
	}
	fCmdqCons = fCmdqProd;
	return 0;
}

int IntelNPUPoL::mmuWriteCr0(u32 v)
{
	wv32(IVPU_MMU_REG_CR0, v);
	if (REGV_POLL_FLD(IVPU_MMU_REG_CR0ACK, VAL, v, TMO_MMU_REG_US)) {
		logf("mmu CR0 0x%x not acked (0x%x)", v, fLastPollVal);
		return -1;
	}
	return 0;
}

/* ivpu: ivpu_mmu_strtab_link_cd */
void IntelNPUPoL::mmuStrtabLink(u32 sid)
{
	u64 cdPhys, len;
	dmaPhys(&fCdtab, 0, &cdPhys, &len);
	u64 *e = (u64 *)(fStrtab.va + sid * IVPU_MMU_STRTAB_ENT_SIZE);
	u64 s0 = FIELD_PREP(IVPU_MMU_STE_0_CFG, IVPU_MMU_STE_0_CFG_S1_TRANS) |
	         FIELD_PREP(IVPU_MMU_STE_0_S1CDMAX, IVPU_MMU_CDTAB_ENT_COUNT_LOG2) |
	         FIELD_PREP(IVPU_MMU_STE_0_S1FMT, IVPU_MMU_STE_0_S1FMT_LINEAR) |
	         IVPU_MMU_STE_0_V | (cdPhys & IVPU_MMU_STE_0_S1CTXPTR_MASK);
	u64 s1 = FIELD_PREP(IVPU_MMU_STE_1_S1DSS, IVPU_MMU_STE_1_S1DSS_TERMINATE) |
	         FIELD_PREP(IVPU_MMU_STE_1_S1CIR, IVPU_MMU_STE_1_S1C_CACHE_NC) |
	         FIELD_PREP(IVPU_MMU_STE_1_S1COR, IVPU_MMU_STE_1_S1C_CACHE_NC) |
	         FIELD_PREP(IVPU_MMU_STE_1_S1CSH, IVPU_MMU_SH_NSH) |
	         FIELD_PREP(IVPU_MMU_STE_1_PRIVCFG, IVPU_MMU_STE_1_PRIVCFG_UNPRIV) |
	         FIELD_PREP(IVPU_MMU_STE_1_INSTCFG, IVPU_MMU_STE_1_INSTCFG_DATA) |
	         FIELD_PREP(IVPU_MMU_STE_1_STRW, IVPU_MMU_STE_1_STRW_NSEL1) |
	         FIELD_PREP(IVPU_MMU_STE_1_CONT, IVPU_MMU_STRTAB_CFG_LOG2SIZE) |
	         IVPU_MMU_STE_1_MEV | IVPU_MMU_STE_1_S1STALLD;
	((volatile u64 *)e)[1] = s1;
	((volatile u64 *)e)[0] = s0;
	cacheFlush(e, IVPU_MMU_STRTAB_ENT_SIZE);
}

/* ivpu: ivpu_mmu_cdtab_entry_set (valid = true) */
int IntelNPUPoL::mmuCdSet(u32 ssid, u64 pgdPhys)
{
	u64 *e = (u64 *)(fCdtab.va + ssid * IVPU_MMU_CDTAB_ENT_SIZE);
	u64 cd0 = FIELD_PREP(IVPU_MMU_CD_0_TCR_T0SZ, IVPU_MMU_T0SZ_48BIT) |
	          FIELD_PREP(IVPU_MMU_CD_0_TCR_TG0, 0) | FIELD_PREP(IVPU_MMU_CD_0_TCR_IRGN0, 0) |
	          FIELD_PREP(IVPU_MMU_CD_0_TCR_ORGN0, 0) | FIELD_PREP(IVPU_MMU_CD_0_TCR_SH0, 0) |
	          FIELD_PREP(IVPU_MMU_CD_0_TCR_IPS, IVPU_MMU_IPS_48BIT) |
	          FIELD_PREP(IVPU_MMU_CD_0_ASID, ssid) | IVPU_MMU_CD_0_TCR_EPD1 | IVPU_MMU_CD_0_AA64 |
	          IVPU_MMU_CD_0_R | IVPU_MMU_CD_0_ASET;
	if (ssid == IVPU_GLOBAL_CONTEXT_MMU_SSID || ssid == IVPU_RESERVED_CONTEXT_MMU_SSID)
		cd0 |= IVPU_MMU_CD_0_A;
	cd0 |= IVPU_MMU_CD_0_V;
	((volatile u64 *)e)[1] = pgdPhys & IVPU_MMU_CD_1_TTB0_MASK;
	((volatile u64 *)e)[2] = 0;
	((volatile u64 *)e)[3] = 0x0000000000007444ULL;
	((volatile u64 *)e)[0] = cd0;
	cacheFlush(e, IVPU_MMU_CDTAB_ENT_SIZE);
	if (!fMmuOn)
		return 0;
	if (mmuCmd(FIELD_PREP(IVPU_MMU_CMD_OPCODE, CMD_CFGI_ALL), FIELD_PREP(IVPU_MMU_CMD_CFGI_1_RANGE, 0x1f)) ||
	    mmuSync()) {
		((volatile u64 *)e)[0] = 0;
		cacheFlush(e, 64);
		return -1;
	}
	return 0;
}

int IntelNPUPoL::mmuInvalidateTlb(u16 ssid)
{
	if (!fMmuOn)
		return 0;
	if (mmuCmd(FIELD_PREP(IVPU_MMU_CMD_OPCODE, CMD_TLBI_NH_ASID) | FIELD_PREP(IVPU_MMU_CMD_TLBI_0_ASID, ssid), 0))
		return -1;
	return mmuSync();
}

/* ivpu: ivpu_mmu_init (config check, structs alloc, strtab init, enable/reset) */
int IntelNPUPoL::mmuInit()
{
	u32 idr0 = rv32(IVPU_MMU_REG_IDR0), idr1 = rv32(IVPU_MMU_REG_IDR1);
	u32 idr3 = rv32(IVPU_MMU_REG_IDR3), idr5 = rv32(IVPU_MMU_REG_IDR5);
	setNum("NPU-MmuIdr0", idr0, 32);
	setNum("NPU-MmuIdr1", idr1, 32);
	setNum("NPU-MmuIdr3", idr3, 32);
	setNum("NPU-MmuIdr5", idr5, 32);
	if (idr0 != IVPU_MMU_IDR0_REF || idr1 != IVPU_MMU_IDR1_REF || idr3 != IVPU_MMU_IDR3_REF ||
	    idr5 != IVPU_MMU_IDR5_REF)
		logf("MMU IDR differs from Linux reference: %08x %08x %08x %08x", idr0, idr1, idr3, idr5);
	if (idr0 == REG_IO_ERROR) {
		logf("MMU registers read all-ones: abort");
		return -1;
	}

	if (!dmaAlloc(&fCdtab, IVPU_MMU_CDTAB_ENT_COUNT * IVPU_MMU_CDTAB_ENT_SIZE, true) ||
	    !dmaAlloc(&fStrtab, IVPU_MMU_STRTAB_ENT_COUNT * IVPU_MMU_STRTAB_ENT_SIZE, true) ||
	    !dmaAlloc(&fCmdq, IVPU_MMU_CMDQ_SIZE, true) || !dmaAlloc(&fEvtq, IVPU_MMU_EVTQ_SIZE, true)) {
		logf("mmu: struct alloc failed");
		return -1;
	}
	mmuStrtabLink(0);
	mmuStrtabLink(3);

	u64 ph, len;
	/* ivpu_mmu_enable -> ivpu_mmu_reset */
	fMmuOn = true;
	bzero(fCmdq.va, IVPU_MMU_CMDQ_SIZE);
	cacheFlush(fCmdq.va, IVPU_MMU_CMDQ_SIZE);
	fCmdqProd = fCmdqCons = 0;
	bzero(fEvtq.va, IVPU_MMU_EVTQ_SIZE);
	cacheFlush(fEvtq.va, IVPU_MMU_EVTQ_SIZE);

	if (mmuWriteCr0(0)) goto fail;
	{
		u32 cr1 = (u32)(FIELD_PREP(IVPU_MMU_CR1_TABLE_SH, IVPU_MMU_SH_ISH) |
		                FIELD_PREP(IVPU_MMU_CR1_TABLE_OC, IVPU_MMU_CACHE_WB) |
		                FIELD_PREP(IVPU_MMU_CR1_TABLE_IC, IVPU_MMU_CACHE_WB) |
		                FIELD_PREP(IVPU_MMU_CR1_QUEUE_SH, IVPU_MMU_SH_ISH) |
		                FIELD_PREP(IVPU_MMU_CR1_QUEUE_OC, IVPU_MMU_CACHE_WB) |
		                FIELD_PREP(IVPU_MMU_CR1_QUEUE_IC, IVPU_MMU_CACHE_WB));
		wv32(IVPU_MMU_REG_CR1, cr1);
	}
	dmaPhys(&fStrtab, 0, &ph, &len);
	wv64(IVPU_MMU_REG_STRTAB_BASE, IVPU_MMU_STRTAB_BASE_RA | (ph & IVPU_MMU_STRTAB_BASE_ADDR_MASK));
	wv32(IVPU_MMU_REG_STRTAB_BASE_CFG, IVPU_MMU_STRTAB_CFG_LOG2SIZE);
	dmaPhys(&fCmdq, 0, &ph, &len);
	wv64(IVPU_MMU_REG_CMDQ_BASE, IVPU_MMU_Q_BASE_RWA | (ph & IVPU_MMU_Q_BASE_ADDR_MASK) | IVPU_MMU_Q_COUNT_LOG2);
	wv32(IVPU_MMU_REG_CMDQ_PROD, 0);
	wv32(IVPU_MMU_REG_CMDQ_CONS, 0);
	{
		u32 val = REG_SET_FLD(IVPU_MMU_REG_CR0, CMDQEN, 0);
		if (mmuWriteCr0(val)) goto fail;
		if (mmuCmd(FIELD_PREP(IVPU_MMU_CMD_OPCODE, CMD_CFGI_ALL), FIELD_PREP(IVPU_MMU_CMD_CFGI_1_RANGE, 0x1f)) ||
		    mmuCmd(FIELD_PREP(IVPU_MMU_CMD_OPCODE, CMD_TLBI_NSNH_ALL), 0) || mmuSync())
			goto fail;
		dmaPhys(&fEvtq, 0, &ph, &len);
		wv64(IVPU_MMU_REG_EVTQ_BASE, IVPU_MMU_Q_BASE_RWA | (ph & IVPU_MMU_Q_BASE_ADDR_MASK) | IVPU_MMU_Q_COUNT_LOG2);
		wv32(IVPU_MMU_REG_EVTQ_PROD_SEC, 0);
		wv32(IVPU_MMU_REG_EVTQ_CONS_SEC, 0);
		val = REG_SET_FLD(IVPU_MMU_REG_CR0, EVTQEN, val);
		if (mmuWriteCr0(val)) goto fail;
		val = REG_SET_FLD(IVPU_MMU_REG_CR0, ATSCHK, val);
		if (mmuWriteCr0(val)) goto fail;
		/* ivpu_mmu_irqs_setup: the MMU IRQ lines stay masked at the ICB level; we poll. */
		wv32(IVPU_MMU_REG_IRQ_CTRL, 0);
		if (REGV_POLL_FLD(IVPU_MMU_REG_IRQ_CTRLACK, VAL, 0, TMO_MMU_REG_US)) goto fail;
		wv32(IVPU_MMU_REG_IRQ_CTRL, IVPU_MMU_IRQ_EVTQ_EN | IVPU_MMU_IRQ_GERROR_EN);
		if (REGV_POLL_FLD(IVPU_MMU_REG_IRQ_CTRLACK, VAL, IVPU_MMU_IRQ_EVTQ_EN | IVPU_MMU_IRQ_GERROR_EN,
		                  TMO_MMU_REG_US)) goto fail;
		val = REG_SET_FLD(IVPU_MMU_REG_CR0, SMMUEN, val);
		if (mmuWriteCr0(val)) goto fail;
	}
	/* ivpu_mmu_enable: second CFGI_ALL + TLBI_NSNH_ALL + SYNC */
	if (mmuCmd(FIELD_PREP(IVPU_MMU_CMD_OPCODE, CMD_CFGI_ALL), FIELD_PREP(IVPU_MMU_CMD_CFGI_1_RANGE, 0x1f)) ||
	    mmuCmd(FIELD_PREP(IVPU_MMU_CMD_OPCODE, CMD_TLBI_NSNH_ALL), 0) || mmuSync())
		goto fail;
	return 0;
fail:
	fMmuOn = false;
	logf("mmu enable failed");
	return -1;
}

void IntelNPUPoL::mmuEvtqDump()
{
	if (!fEvtq.va)
		return;
	u32 prod = rv32(IVPU_MMU_REG_EVTQ_PROD_SEC);
	u32 cons = rv32(IVPU_MMU_REG_EVTQ_CONS_SEC);
	setNum("NPU-MmuEvtqProd", prod, 32);
	setNum("NPU-MmuGerror", rv32(IVPU_MMU_REG_GERROR), 32);
	for (int n = 0; n < 4 && prod != REG_IO_ERROR && ((cons ^ prod) & IVPU_MMU_Q_WRAP_MASK); n++) {
		u32 *ev = (u32 *)(fEvtq.va + IVPU_MMU_Q_IDX(cons) * IVPU_MMU_EVTQ_CMD_SIZE);
		cacheFlush(ev, 32);
		logf("MMU event op 0x%x ssid %u sid %u in 0x%llx fetch 0x%llx", ev[0] & 0xff,
		     (ev[0] >> 12) & 0xfffff, ev[1], ((u64)ev[5] << 32) | ev[4], ((u64)ev[7] << 32) | ev[6]);
		cons = (cons + 1) & IVPU_MMU_Q_WRAP_MASK;
	}
}

NpuPgLevel *IntelNPUPoL::pgNew()
{
	NpuPgLevel *l = (NpuPgLevel *)IOMallocZero(sizeof(NpuPgLevel));
	if (!l)
		return nullptr;
	if (!dmaAlloc(&l->page, PAGE_SIZE, true)) {
		IOFree(l, sizeof(*l));
		return nullptr;
	}
	return l;
}

void IntelNPUPoL::pgFree(NpuPgLevel *l, int level)
{
	if (!l)
		return;
	if (l->child) {
		for (int i = 0; i < 512; i++)
			pgFree(l->child[i], level + 1);
		IOFree(l->child, 512 * sizeof(NpuPgLevel *));
	}
	dmaFree(&l->page);
	IOFree(l, sizeof(*l));
}

/* ivpu: ivpu_mmu_context_map_page (global context, 4 KiB pages, no CONT hint) */
int IntelNPUPoL::pgMapPage(u64 vpu, u64 phys, u64 prot)
{
	u32 idx[4] = { (u32)FIELD_GET(IVPU_MMU_PGD_INDEX_MASK, vpu), (u32)FIELD_GET(IVPU_MMU_PUD_INDEX_MASK, vpu),
	               (u32)FIELD_GET(IVPU_MMU_PMD_INDEX_MASK, vpu), (u32)FIELD_GET(IVPU_MMU_PTE_INDEX_MASK, vpu) };
	if (!fGctxPgd && !(fGctxPgd = pgNew()))
		return -1;
	NpuPgLevel *l = fGctxPgd;
	for (int lvl = 0; lvl < 3; lvl++) {
		if (!l->child) {
			l->child = (NpuPgLevel **)IOMallocZero(512 * sizeof(NpuPgLevel *));
			if (!l->child)
				return -1;
		}
		NpuPgLevel *c = l->child[idx[lvl]];
		if (!c) {
			if (!(c = pgNew()))
				return -1;
			l->child[idx[lvl]] = c;
			u64 ph, len;
			dmaPhys(&c->page, 0, &ph, &len);
			((u64 *)l->page.va)[idx[lvl]] = ph | IVPU_MMU_ENTRY_VALID;
		}
		l = c;
	}
	((u64 *)l->page.va)[idx[3]] = phys | prot;
	return 0;
}

static void flushTree(NpuPgLevel *l)
{
	if (!l)
		return;
	__asm__ volatile("mfence" ::: "memory");
	for (u64 o = 0; o < PAGE_SIZE; o += 64)
		__asm__ volatile("clflush (%0)" ::"r"(l->page.va + o) : "memory");
	if (l->child)
		for (int i = 0; i < 512; i++)
			flushTree(l->child[i]);
	__asm__ volatile("mfence" ::: "memory");
}

/* ivpu: ivpu_mmu_context_map_sgt for the global context */
int IntelNPUPoL::mapBuf(NpuDmaBuf *b, u64 vpu, bool coherent)
{
	u64 prot = IVPU_MMU_ENTRY_MAPPED;
	if (coherent || fSnoop)
		prot |= IVPU_MMU_ENTRY_FLAG_LLC_COHERENT;
	for (u64 off = 0; off < b->size;) {
		u64 ph, len;
		if (!dmaPhys(b, off, &ph, &len))
			return -1;
		for (u64 p = 0; p < len && off + p < b->size; p += PAGE_SIZE)
			if (pgMapPage(vpu + off + p, ph + p, prot))
				return -1;
		off += len;
	}
	flushTree(fGctxPgd);
	b->vpu = vpu;
	b->coherent = coherent || fSnoop;
	if (!fGctxCdValid) {
		u64 ph, len;
		dmaPhys(&fGctxPgd->page, 0, &ph, &len);
		if (mmuCdSet(IVPU_GLOBAL_CONTEXT_MMU_SSID, ph))
			return -1;
		fGctxCdValid = true;
	}
	return mmuInvalidateTlb(IVPU_GLOBAL_CONTEXT_MMU_SSID);
}

int IntelNPUPoL::allocMapped(NpuDmaBuf *b, u64 size, u64 vpu, bool coherent)
{
	if (!dmaAlloc(b, size, false)) {
		logf("alloc %llu bytes failed", size);
		return -1;
	}
	if (mapBuf(b, vpu, coherent)) {
		logf("map at 0x%llx failed", vpu);
		return -1;
	}
	return 0;
}

/* simple bump allocator over the global range (Linux uses drm_mm, 64K-aligned for >= 64K) */
u64 IntelNPUPoL::globalAlloc(u64 size)
{
	u64 align = size >= SZ_64K ? SZ_64K : SZ_4K;
	u64 a = (fGlobalNext + align - 1) & ~(align - 1);
	if (a + size > RANGE_GLOBAL_START + RANGE_GLOBAL_SIZE)
		return 0;
	fGlobalNext = a + size;
	return a;
}

/* ======================================================================================= */
/* Firmware + IPC                                                                          */
/* ======================================================================================= */

/* ivpu: ivpu_fw_parse (37xx ranges) */
int IntelNPUPoL::fwParse()
{
	const u8 *data = npupol_fw_start;
	u64 fsize = (u64)(npupol_fw_end - npupol_fw_start);
	const struct vpu_firmware_header *h = (const struct vpu_firmware_header *)data;
	if (fsize <= FW_FILE_IMAGE_OFFSET || h->header_version != VPU_FW_HEADER_VERSION) {
		logf("firmware blob invalid (size %llu)", fsize);
		return -1;
	}
	u64 rtEnd = RANGE_RUNTIME_START + RANGE_RUNTIME_SIZE;
	fFwBpAddr = h->boot_params_load_address;
	fFwVerAddr = h->firmware_version_load_address;
	fFwRuntimeAddr = h->image_load_address;
	fFwRuntimeSize = (u64)h->runtime_size - 4096 - 4096;
	fFwImageSize = h->image_size;
	fFwEntry = h->entry_point;
	fFwShaveSize = ((u64)h->shave_nn_fw_size + PAGE_SIZE - 1) & ~(u64)(PAGE_SIZE - 1);
	if (fFwBpAddr < RANGE_RUNTIME_START || fFwBpAddr + 4096 > rtEnd ||
	    fFwVerAddr < RANGE_RUNTIME_START || fFwVerAddr + 4096 > rtEnd ||
	    ((h->firmware_version_size + 4095) & ~4095u) != 4096 ||
	    fFwRuntimeAddr < RANGE_RUNTIME_START || fFwRuntimeAddr + fFwRuntimeSize > rtEnd ||
	    (fFwRuntimeAddr & 4095) || (fFwRuntimeSize & 4095) || fFwRuntimeSize < fFwImageSize ||
	    FW_FILE_IMAGE_OFFSET + fFwImageSize > fsize ||
	    fFwEntry < fFwRuntimeAddr || fFwEntry + 4096 > fFwRuntimeAddr + fFwImageSize ||
	    h->shave_nn_fw_size > FW_SHAVE_NN_MAX_SIZE || h->ro_section_size != 0) {
		logf("firmware header failed the ivpu_fw_parse checks");
		return -1;
	}
	strlcpy(fFwVersion, (const char *)data + VPU_FW_HEADER_SIZE, sizeof(fFwVersion));
	u32 boot = h->api_version[VPU_BOOT_API_VER_INDEX], jsm = h->api_version[VPU_JSM_API_VER_INDEX];
	if ((boot >> 16) < 3 || (jsm >> 16) < 3) {
		logf("firmware API too old: boot %u.%u jsm %u.%u", boot >> 16, boot & 0xffff, jsm >> 16, jsm & 0xffff);
		return -1;
	}
	char api[48];
	snprintf(api, sizeof(api), "boot %u.%u jsm %u.%u", boot >> 16, boot & 0xffff, jsm >> 16, jsm & 0xffff);
	setProperty("NPU-FirmwareVersion", fFwVersion);
	setProperty("NPU-FirmwareApi", api);
	setNum("NPU-FirmwareSize", fsize, 32);
	logf("firmware %s (%s), image %llu bytes, entry 0x%llx", fFwVersion, api, fFwImageSize, fFwEntry);
	return 0;
}

/* ivpu: ivpu_fw_boot_params_setup (cold boot, OS scheduling mode) */
void IntelNPUPoL::bootParamsSetup()
{
	struct vpu_boot_params *bp = (struct vpu_boot_params *)fBp.va;
	bzero(bp, sizeof(*bp));
	bp->boot_type = VPU_BOOT_TYPE_COLDBOOT;
	bp->magic = VPU_BOOT_PARAMS_MAGIC;
	bp->vpu_id = fPci->getBusNumber();
	bp->perf_clk_frequency = 0; /* hw->pll.profiling_freq is 0 unless debugfs changes it */
	bp->shared_region_base = RANGE_GLOBAL_START;
	bp->shared_region_size = (u32)RANGE_GLOBAL_SIZE;
	bp->ipc_header_area_start = fIpcRx.vpu;
	bp->ipc_header_area_size = (u32)(fIpcRx.size / 2);
	bp->ipc_payload_area_start = fIpcRx.vpu + fIpcRx.size / 2;
	bp->ipc_payload_area_size = (u32)(fIpcRx.size / 2);
	bp->global_aliased_pio_base = RANGE_USER_START;
	bp->global_aliased_pio_size = (u32)RANGE_USER_SIZE;
	bp->autoconfig = 1;
	bp->cache_defaults[VPU_BOOT_L2_CACHE_CFG_NN].use = 1;
	bp->cache_defaults[VPU_BOOT_L2_CACHE_CFG_NN].cfg = (u32)(RANGE_SHAVE_START >> 31);
	if (fShave.va)
		bp->shave_nn_fw_base = fShave.vpu;
	bp->watchdog_irq_mss = WATCHDOG_MSS_REDIRECT;
	bp->watchdog_irq_nce = WATCHDOG_NCE_REDIRECT;
	bp->si_stepping = fPci->configRead8(kIOPCIConfigRevisionID);
	bp->device_id = fPci->configRead16(kIOPCIConfigDeviceID);
	bp->feature_exclusion = fTileFuse;
	bp->sku = fSku;
	bp->min_freq_pll_ratio = fMinRatio;
	bp->pn_freq_pll_ratio = fPnRatio;
	bp->max_freq_pll_ratio = fMaxRatio;
	bp->default_trace_level = IVPU_FW_LOG_ERROR;
	bp->tracing_buff_message_format_mask = BIT_ULL(VPU_TRACING_FORMAT_STRING);
	bp->trace_destination_mask = VPU_TRACE_DESTINATION_VERBOSE_TRACING;
	bp->trace_hw_component_mask = ~0ULL;
	bp->crit_tracing_buff_addr = fLogCrit.vpu;
	bp->crit_tracing_buff_size = (u32)fLogCrit.size;
	bp->verbose_tracing_buff_addr = fLogVerb.vpu;
	bp->verbose_tracing_buff_size = (u32)fLogVerb.size;
	bp->punit_telemetry_sram_base = rb32(VPU_HW_BTRS_MTL_VPU_TELEMETRY_OFFSET);
	bp->punit_telemetry_sram_size = rb32(VPU_HW_BTRS_MTL_VPU_TELEMETRY_SIZE);
	bp->vpu_telemetry_enable = rb32(VPU_HW_BTRS_MTL_VPU_TELEMETRY_ENABLE);
	bp->vpu_scheduling_mode = VPU_SCHEDULING_MODE_OS;
	bp->dvfs_mode = 0;
	bp->d0i3_delayed_entry = 1;
	bp->d0i3_residency_time_us = 0;
	bp->d0i3_entry_vpu_ts = 0;
	bp->power_profile = 0;
	bp->vpu_uses_ecc_mca_signal = 0; /* < 50xx */
	clock_sec_t s;
	clock_usec_t us;
	clock_get_calendar_microtime(&s, &us);
	bp->system_time_us = (u64)s * 1000000ULL + us;
	cacheFlush(bp, sizeof(*bp));
}

/*
 * ivpu: ivpu_ipc_irq_handler, polled. Drains the IPC FIFO. A boot message sets *gotBoot;
 * a JSM reply on wantChannel/wantReqId is copied to respOut. Everything is marked free.
 * Returns the number of messages drained.
 */
int IntelNPUPoL::ipcDrain(u32 wantChannel, u32 wantReqId, bool *gotBoot, void *respOut, u32 respLen)
{
	int n = 0;
	for (int guard = 0; guard < 64; guard++) {
		u32 stat = rv32(VPU_37XX_HOST_SS_TIM_IPC_FIFO_STAT);
		if (stat == REG_IO_ERROR || !REG_GET_FLD(VPU_37XX_HOST_SS_TIM_IPC_FIFO_STAT, FILL_LEVEL, stat))
			break;
		u32 addr = rv32(VPU_37XX_HOST_SS_TIM_IPC_FIFO_ATM);
		if (addr == REG_IO_ERROR)
			break;
		n++;
		if (addr < fIpcRx.vpu || (u64)addr + sizeof(NpuIpcHdr) > fIpcRx.vpu + fIpcRx.size) {
			logf("IPC msg 0x%x out of range", addr);
			continue;
		}
		NpuIpcHdr *hdr = (NpuIpcHdr *)(fIpcRx.va + (addr - fIpcRx.vpu));
		if (!fIpcRx.coherent)
			cacheFlush(hdr, sizeof(*hdr));
		struct vpu_jsm_msg *jsm = nullptr;
		if (hdr->channel == IVPU_IPC_CHAN_BOOT_MSG) {
			if (gotBoot && hdr->data_addr == IVPU_IPC_BOOT_MSG_DATA_ADDR)
				*gotBoot = true;
			else
				logf("boot msg with data 0x%x", hdr->data_addr);
		} else if (hdr->data_addr >= fIpcRx.vpu &&
		           (u64)hdr->data_addr + sizeof(*jsm) <= fIpcRx.vpu + fIpcRx.size) {
			jsm = (struct vpu_jsm_msg *)(fIpcRx.va + (hdr->data_addr - fIpcRx.vpu));
			if (!fIpcRx.coherent)
				cacheFlush(jsm, sizeof(*jsm));
			if (respOut && hdr->channel == wantChannel && jsm->request_id == wantReqId)
				memcpy(respOut, jsm, (respLen < (u32)sizeof(*jsm) ? respLen : (u32)sizeof(*jsm)));
			else
				logf("unsolicited JSM msg type 0x%x on channel %u", jsm->type, hdr->channel);
		} else {
			logf("JSM msg 0x%x out of range", hdr->data_addr);
		}
		/* ivpu_ipc_rx_mark_free */
		hdr->status = IVPU_IPC_HDR_FREE;
		if (jsm)
			jsm->status = VPU_JSM_MSG_FREE;
		cacheFlush(hdr, sizeof(*hdr));
		if (jsm)
			cacheFlush(jsm, sizeof(*jsm));
	}
	return n;
}

/* ivpu: ivpu_wait_for_ready (polled, 1000 ms) */
int IntelNPUPoL::waitForReady()
{
	u64 deadline, t0 = mach_absolute_time(), ns;
	clock_interval_to_deadline(TMO_BOOT_MS, kMillisecondScale, &deadline);
	bool boot = false;
	while (!boot) {
		ipcDrain(~0u, 0, &boot, nullptr, 0);
		if (boot)
			break;
		if (mach_absolute_time() > deadline)
			return -1;
		IODelay(100);
	}
	absolutetime_to_nanoseconds(mach_absolute_time() - t0, &ns);
	setNum("NPU-BootReadyMicroseconds", ns / 1000, 32);
	return 0;
}

/* ivpu: ivpu_jsm_get_heartbeat via ivpu_ipc_send_receive_internal (polled) */
int IntelNPUPoL::jsmHeartbeat(u64 *hb)
{
	u32 nslots = (u32)(fIpcTx.size / sizeof(NpuIpcTxBuf));
	u32 slot = fTxSlot++ % nslots;
	NpuIpcTxBuf *tx = (NpuIpcTxBuf *)(fIpcTx.va + slot * sizeof(NpuIpcTxBuf));
	u32 txVpu = (u32)(fIpcTx.vpu + slot * sizeof(NpuIpcTxBuf));
	struct vpu_jsm_msg resp;

	if (!fIpcTx.coherent)
		cacheFlush(tx, sizeof(*tx));
	if (tx->ipc.status != IVPU_IPC_HDR_FREE || tx->jsm.status != VPU_JSM_MSG_FREE)
		logf("tx slot %u not released by firmware yet", slot);
	bzero(tx, sizeof(*tx));
	tx->ipc.data_addr = txVpu + (u32)offsetof(NpuIpcTxBuf, jsm);
	tx->ipc.data_size = sizeof(struct vpu_jsm_msg);
	tx->ipc.channel = VPU_IPC_CHAN_ASYNC_CMD;
	tx->ipc.src_node = 0;
	tx->ipc.dst_node = 1;
	tx->ipc.status = IVPU_IPC_HDR_ALLOCATED;
	tx->jsm.type = VPU_JSM_MSG_QUERY_ENGINE_HB;
	tx->jsm.status = VPU_JSM_MSG_ALLOCATED;
	tx->jsm.payload.query_engine_hb.engine_idx = VPU_ENGINE_COMPUTE;
	tx->jsm.request_id = ++fReqId;
	cacheFlush(tx, sizeof(*tx));
	wv32(VPU_37XX_CPU_SS_TIM_IPC_FIFO, txVpu);

	bzero(&resp, sizeof(resp));
	u64 deadline;
	clock_interval_to_deadline(TMO_JSM_MS, kMillisecondScale, &deadline);
	while (resp.request_id != fReqId) {
		ipcDrain(VPU_IPC_CHAN_ASYNC_CMD, fReqId, nullptr, &resp, sizeof(resp));
		if (resp.request_id == fReqId)
			break;
		if (mach_absolute_time() > deadline) {
			logf("heartbeat: no reply within %u ms", TMO_JSM_MS);
			return -1;
		}
		IODelay(100);
	}
	if (resp.type != VPU_JSM_MSG_QUERY_ENGINE_HB_DONE || resp.result != VPU_JSM_STATUS_SUCCESS) {
		logf("heartbeat: bad reply type 0x%x result 0x%x", resp.type, resp.result);
		return -1;
	}
	*hb = resp.payload.query_engine_hb_done.heartbeat;
	return 0;
}

/* ======================================================================================= */
/* Flow                                                                                    */
/* ======================================================================================= */

int IntelNPUPoL::bootSequence()
{
	u64 t0 = mach_absolute_time(), ns;

	setStep("pci");
	fCmdOrig = fPci->configRead16(kIOPCIConfigCommand);
	setNum("NPU-PciCommandAtStart", fCmdOrig, 16);
	UInt8 pmcsrOff = 0;
	if (fPci->findPCICapability(kIOPCIPowerManagementCapability, &pmcsrOff)) {
		u16 pmcsr = fPci->configRead16(pmcsrOff + 4);
		setNum("NPU-PciPmcsrAtStart", pmcsr, 16);
		if ((pmcsr & 3) != 0) {
			logf("PCI function is in D%u, not D0: abort (no PCI PM writes by design)", pmcsr & 3);
			return -1;
		}
	}
	fRegvMap = fPci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress0, kIOMapInhibitCache);
	fRegbMap = fPci->mapDeviceMemoryWithRegister(kIOPCIConfigBaseAddress4, kIOMapInhibitCache);
	if (!fRegvMap || !fRegbMap) {
		logf("BAR0/BAR4 map failed");
		return -1;
	}
	fRegv = (volatile u8 *)fRegvMap->getVirtualAddress();
	fRegvLen = fRegvMap->getLength();
	fRegb = (volatile u8 *)fRegbMap->getVirtualAddress();
	fRegbLen = fRegbMap->getLength();
	setNum("NPU-Bar0Length", fRegvLen, 64);
	setNum("NPU-Bar4Length", fRegbLen, 64);
	if (fRegvLen < 0x06100000 || fRegbLen < 0x200) {
		logf("BAR sizes unexpected: %llu / %llu", fRegvLen, fRegbLen);
		return -1;
	}
	/* ivpu_pci_init: clear PCIe DEVSTA errors, enable memory + bus mastering */
	UInt8 pcieOff = 0;
	if (fPci->findPCICapability(kIOPCICapabilityIDPCIExpress, &pcieOff)) {
		/* same as Linux pcie_capability_clear_word(pdev, PCI_EXP_DEVSTA, 0x3f) */
		u16 devsta = fPci->configRead16(pcieOff + 0x0a);
		setNum("NPU-PcieDevStaAtStart", devsta, 16);
		fPci->configWrite16(pcieOff + 0x0a, (u16)(devsta & ~0x3f));
	}
	fPci->setMemoryEnable(true);

	setStep("hw-init");
	if (hwInit())
		return -1;

	setStep("power-up");
	if (powerUp())
		return -1;

	/* Bus mastering only once the NPU is powered and right before the MMU needs DMA. */
	fPci->setBusMasterEnable(true);
	fBmeSet = true;

	setStep("mmu");
	if (mmuInit())
		return -1;
	/* ivpu_mmu_reserved_context_init: SSID 1 with an empty root table */
	if (!dmaAlloc(&fRctxPgd, PAGE_SIZE, true)) {
		logf("reserved ctx alloc failed");
		return -1;
	}
	{
		u64 ph, len;
		dmaPhys(&fRctxPgd, 0, &ph, &len);
		if (mmuCdSet(IVPU_RESERVED_CONTEXT_MMU_SSID, ph))
			return -1;
	}

	setStep("fw-mem");
	if (fwParse())
		return -1;
	fGlobalNext = RANGE_GLOBAL_START;
	/* ivpu_fw_mem_init order: bp, fw_ver, runtime (WC), crit log, verbose log (cached), shave (WC) */
	if (allocMapped(&fBp, 4096, fFwBpAddr, false) ||
	    allocMapped(&fFwVer, 4096, fFwVerAddr, false) ||
	    allocMapped(&fRuntime, fFwRuntimeSize, fFwRuntimeAddr, false) ||
	    allocMapped(&fLogCrit, IVPU_FW_CRITICAL_BUFFER_SIZE, globalAlloc(IVPU_FW_CRITICAL_BUFFER_SIZE), true) ||
	    allocMapped(&fLogVerb, IVPU_FW_VERBOSE_BUFFER_SMALL_SIZE, globalAlloc(IVPU_FW_VERBOSE_BUFFER_SMALL_SIZE), true))
		return -1;
	if (fFwShaveSize && allocMapped(&fShave, fFwShaveSize, RANGE_SHAVE_START, false))
		return -1;
	/* ivpu_ipc_init: 16K tx, 16K rx (WC) in the global range */
	if (allocMapped(&fIpcTx, SZ_16K, globalAlloc(SZ_16K), false) ||
	    allocMapped(&fIpcRx, SZ_16K, globalAlloc(SZ_16K), false))
		return -1;

	setStep("fw-load");
	bootParamsSetup();
	/* ivpu_fw_load: zero [runtime, image), copy image */
	u64 imageOff = fFwRuntimeAddr - fFwRuntimeAddr; /* image_load_offset (0 for this header) */
	memcpy(fRuntime.va + imageOff, npupol_fw_start + FW_FILE_IMAGE_OFFSET, fFwImageSize);
	cacheFlush(fRuntime.va, fRuntime.size);

	setStep("fw-boot");
	snoopDisable();
	tbuMmuEnable();
	socCpuBoot();
	fFwRunning = true;
	if (waitForReady()) {
		logf("firmware did not send the boot-ready message within %u ms", TMO_BOOT_MS);
		u32 icb = rv32(VPU_37XX_HOST_SS_ICB_STATUS_0);
		setNum("NPU-IcbStatus0", icb, 32);
		setNum("NPU-BtrsIrqStat", rb32(VPU_HW_BTRS_MTL_INTERRUPT_STAT), 32);
		mmuEvtqDump();
		return -1;
	}
	setStep("ready");
	setProperty("NPU-BootHandshake", true);
	setNum("NPU-PllCurrentRatio", rb32(VPU_HW_BTRS_MTL_CURRENT_PLL) & 0xffff, 32);
	absolutetime_to_nanoseconds(mach_absolute_time() - t0, &ns);
	setNum("NPU-BootTotalMilliseconds", ns / 1000000, 32);
	logf("firmware boot handshake OK in %llu ms", ns / 1000000);
	return 0;
}

void IntelNPUPoL::freeAllBuffers()
{
	NpuDmaBuf *bufs[] = { &fBp, &fFwVer, &fRuntime, &fLogCrit, &fLogVerb, &fShave, &fIpcTx, &fIpcRx,
	                      &fRctxPgd, &fCdtab, &fStrtab, &fCmdq, &fEvtq };
	for (NpuDmaBuf *b : bufs)
		dmaFree(b);
	pgFree(fGctxPgd, 0);
	fGctxPgd = nullptr;
	fGctxCdValid = false;
}

/* ivpu: ivpu_prepare_for_reset + ivpu_shutdown + buffer release. Caller holds fLock. */
void IntelNPUPoL::teardownLocked(const char *why)
{
	bool downOk = true;
	if (fPowered) {
		downOk = powerDown() == 0;
		fPowered = false;
	}
	fFwRunning = false;
	fMmuOn = false;
	if (fBmeSet) {
		fPci->setBusMasterEnable(false);
		fBmeSet = false;
	}
	if (fPci && !(fCmdOrig & kIOPCICommandMemorySpace))
		fPci->setMemoryEnable(false);
	if (downOk && !fLeakBuffers) {
		freeAllBuffers();
	} else if (!downOk) {
		/* The NPU did not confirm reset: keep its DMA memory allocated (bus mastering is off). */
		fLeakBuffers = true;
		logf("power-down not confirmed: DMA buffers intentionally kept allocated");
	}
	if (fRegvMap) { fRegvMap->release(); fRegvMap = nullptr; fRegv = nullptr; }
	if (fRegbMap) { fRegbMap->release(); fRegbMap = nullptr; fRegb = nullptr; }
	setProperty("NPU-PowerDownOk", downOk);
	setProperty("NPU-State", why);
	logf("teardown (%s), power down %s", why, downOk ? "ok" : "FAILED");
}

void IntelNPUPoL::bootThunk(thread_call_param_t p0, thread_call_param_t)
{
	((IntelNPUPoL *)p0)->bootWork();
}

void IntelNPUPoL::hbThunk(thread_call_param_t p0, thread_call_param_t)
{
	((IntelNPUPoL *)p0)->hbWork();
}

void IntelNPUPoL::bootWork()
{
	IOLockLock(fLock);
	if (fStopping) {
		IOLockUnlock(fLock);
		return;
	}
	setProperty("NPU-State", "booting");
	int ret = bootSequence();
	if (ret) {
		fBootErrors++;
		setProperty("NPU-BootHandshake", false);
		teardownLocked("failed");
		IOLockUnlock(fLock);
		return;
	}
	u64 hb1 = 0, hb2 = 0;
	bool hbOk = jsmHeartbeat(&hb1) == 0;
	if (hbOk) {
		IOLockUnlock(fLock);
		IOSleep(1000);
		IOLockLock(fLock);
		hbOk = fFwRunning && jsmHeartbeat(&hb2) == 0;
	}
	if (hbOk) {
		fHbLast = hb2;
		fHbCount = 2;
		setNum("NPU-Heartbeat", hb2, 64);
		setNum("NPU-HeartbeatFirst", hb1, 64);
		setProperty("NPU-HeartbeatAdvancing", hb2 > hb1);
		logf("heartbeat %llu -> %llu", hb1, hb2);
	} else {
		setProperty("NPU-HeartbeatAdvancing", false);
		fHbFail++;
	}
	if (fMode == 2 && hbOk && fFwRunning) {
		setProperty("NPU-State", "running");
		u64 dl;
		clock_interval_to_deadline(10, kSecondScale, &dl);
		thread_call_enter_delayed(fHbCall, dl);
	} else if (fPowered || fFwRunning || fRegvMap) {
		teardownLocked(hbOk ? "tested-and-powered-down" : "heartbeat-failed");
	}
	IOLockUnlock(fLock);
}

void IntelNPUPoL::hbWork()
{
	IOLockLock(fLock);
	if (fStopping || !fFwRunning) {
		IOLockUnlock(fLock);
		return;
	}
	u64 hb = 0;
	if (jsmHeartbeat(&hb) == 0) {
		setProperty("NPU-HeartbeatAdvancing", hb > fHbLast);
		fHbLast = hb;
		fHbCount++;
		setNum("NPU-Heartbeat", hb, 64);
		setNum("NPU-HeartbeatCount", fHbCount, 32);
		setNum("NPU-PllCurrentRatio", rb32(VPU_HW_BTRS_MTL_CURRENT_PLL) & 0xffff, 32);
		u64 dl;
		clock_interval_to_deadline(10, kSecondScale, &dl);
		thread_call_enter_delayed(fHbCall, dl);
	} else {
		fHbFail++;
		setNum("NPU-HeartbeatFailures", fHbFail, 32);
		teardownLocked("heartbeat-lost");
	}
	IOLockUnlock(fLock);
}

/* ======================================================================================= */
/* IOService                                                                               */
/* ======================================================================================= */

IOService *IntelNPUPoL::probe(IOService *provider, SInt32 *score)
{
	u32 mode = 0, off = 0;
	if (!PE_parse_boot_argn("npupol", &mode, sizeof(mode)) || mode == 0 || mode > 2)
		return nullptr; /* default: not even claimed */
	if (PE_parse_boot_argn("-npupoloff", &off, sizeof(off)))
		return nullptr;
	if (!OSDynamicCast(IOPCIDevice, provider))
		return nullptr;
	return IOService::probe(provider, score);
}

bool IntelNPUPoL::start(IOService *provider)
{
	if (!IOService::start(provider))
		return false;
	fPci = OSDynamicCast(IOPCIDevice, provider);
	if (!fPci)
		return false;
	fPci->retain();
	PE_parse_boot_argn("npupol", &fMode, sizeof(fMode));
	u32 v = 0;
	if (PE_parse_boot_argn("npupoldelay", &v, sizeof(v)) && v <= 600)
		fDelaySec = v;
	if (PE_parse_boot_argn("npupolsnoop", &v, sizeof(v)))
		fSnoop = v != 0;
	u16 did = fPci->configRead16(kIOPCIConfigDeviceID);
	if (did != 0x7d1d && did != 0xad1d) {
		IOLog("NPUPoL: device 0x%04x is not a 37xx NPU\n", did);
		return false;
	}
	fLock = IOLockAlloc();
	fLog = OSArray::withCapacity(16);
	fBootCall = thread_call_allocate(bootThunk, this);
	fHbCall = thread_call_allocate(hbThunk, this);
	if (!fLock || !fLog || !fBootCall || !fHbCall)
		return false;

	setProperty("NPU-DriverVersion", NPUPOL_VERSION);
	setNum("NPU-Mode", fMode, 32);
	setProperty("NPU-ForceSnoop", fSnoop);
	setProperty("NPU-State", "armed");
	logf("v%s armed: mode %u, boot in %u s, snoop %d, device 0x%04x", NPUPOL_VERSION, fMode, fDelaySec,
	     fSnoop, did);

	PMinit();
	provider->joinPMtree(this);
	registerPowerDriver(this, gPowerStates, 2);
	fPmJoined = true;

	u64 dl;
	clock_interval_to_deadline(fDelaySec, kSecondScale, &dl);
	thread_call_enter_delayed(fBootCall, dl);
	registerService();
	return true;
}

IOReturn IntelNPUPoL::setPowerState(unsigned long state, IOService *)
{
	if (state == 0 && fLock) {
		IOLockLock(fLock);
		if (fPowered || fFwRunning)
			teardownLocked("stopped-for-sleep");
		IOLockUnlock(fLock);
	}
	return kIOPMAckImplied;
}

void IntelNPUPoL::systemWillShutdown(IOOptionBits specifier)
{
	if (fLock) {
		IOLockLock(fLock);
		fStopping = true;
		if (fPowered || fFwRunning)
			teardownLocked("shutdown");
		IOLockUnlock(fLock);
	}
	IOService::systemWillShutdown(specifier);
}

void IntelNPUPoL::stop(IOService *provider)
{
	if (fLock) {
		IOLockLock(fLock);
		fStopping = true;
		IOLockUnlock(fLock);
	}
	if (fBootCall)
		thread_call_cancel_wait(fBootCall);
	if (fHbCall)
		thread_call_cancel_wait(fHbCall);
	if (fLock) {
		IOLockLock(fLock);
		if (fPowered || fFwRunning || fRegvMap)
			teardownLocked("stopped");
		IOLockUnlock(fLock);
	}
	if (fPmJoined) {
		PMstop();
		fPmJoined = false;
	}
	IOService::stop(provider);
}

void IntelNPUPoL::free()
{
	if (fBootCall) { thread_call_free(fBootCall); fBootCall = nullptr; }
	if (fHbCall) { thread_call_free(fHbCall); fHbCall = nullptr; }
	if (fLock) { IOLockFree(fLock); fLock = nullptr; }
	OSSafeReleaseNULL(fLog);
	OSSafeReleaseNULL(fPci);
	IOService::free();
}
