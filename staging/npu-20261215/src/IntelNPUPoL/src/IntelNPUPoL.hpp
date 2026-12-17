/* SPDX-License-Identifier: GPL-2.0-only */
/*
 * IntelNPUPoL - proof-of-life driver for the Intel NPU 37xx (Meteor Lake / Arrow Lake-H,
 * PCI 8086:7D1D) on macOS. Boot path ported from Linux drivers/accel/ivpu
 * (Copyright (C) 2020-2026 Intel Corporation, GPL-2.0-only).
 *
 * Opt-in only: does nothing unless boot-arg npupol=1 (boot, heartbeat, power down) or
 * npupol=2 (boot and keep running with a periodic heartbeat) is set.
 */
#ifndef INTEL_NPU_POL_HPP
#define INTEL_NPU_POL_HPP

#include <IOKit/IOService.h>
#include <IOKit/IOLib.h>
#include <IOKit/IOLocks.h>
#include <IOKit/IOMemoryDescriptor.h>
#include <IOKit/IOBufferMemoryDescriptor.h>
#include <IOKit/IODMACommand.h>
#include <IOKit/pci/IOPCIDevice.h>
#include <kern/thread_call.h>

#include "compat.h"

#define NPUPOL_VERSION "0.1.1"

struct NpuDmaBuf {
	IOBufferMemoryDescriptor *md;
	IODMACommand *dma;
	u8 *va;
	u64 size;
	u64 vpu;       /* NPU virtual address (0 = not mapped into the NPU MMU) */
	bool coherent; /* mapped with the LLC_COHERENT (snooped) PTE flag */
};

/* One level of the NPU's 4-level page table. */
struct NpuPgLevel {
	NpuDmaBuf page;          /* 512 x u64 entries, read by the NPU MMU */
	NpuPgLevel **child;      /* 512 child pointers (NULL at the PTE level) */
};

class IntelNPUPoL : public IOService {
	OSDeclareDefaultStructors(IntelNPUPoL)

public:
	IOService *probe(IOService *provider, SInt32 *score) override;
	bool start(IOService *provider) override;
	void stop(IOService *provider) override;
	void free() override;
	IOReturn setPowerState(unsigned long state, IOService *whatDevice) override;
	void systemWillShutdown(IOOptionBits specifier) override;

private:
	/* --- configuration --- */
	u32 fMode = 0;          /* 1 = test then power down, 2 = keep running */
	u32 fDelaySec = 20;
	bool fSnoop = false;    /* npupolsnoop=1: Linux ivpu force_snoop semantics */

	/* --- OS objects --- */
	IOPCIDevice *fPci = nullptr;
	IOMemoryMap *fRegvMap = nullptr;
	IOMemoryMap *fRegbMap = nullptr;
	volatile u8 *fRegv = nullptr;
	volatile u8 *fRegb = nullptr;
	u64 fRegvLen = 0, fRegbLen = 0;
	IOLock *fLock = nullptr;
	thread_call_t fBootCall = nullptr;
	thread_call_t fHbCall = nullptr;
	bool fStopping = false;
	bool fPmJoined = false;
	OSArray *fLog = nullptr;

	/* --- device state (protected by fLock) --- */
	bool fBmeSet = false;
	u16 fCmdOrig = 0;
	bool fPowered = false;
	bool fFwRunning = false;
	bool fMmuOn = false;
	bool fLeakBuffers = false;
	u32 fBootErrors = 0;

	/* hw info */
	u8 fMinRatio = 0, fMaxRatio = 0, fPnRatio = 0;
	u16 fWpConfig = 0;
	u32 fTileFuse = 0, fSku = 0;
	u32 fLastPollVal = 0;

	/* MMU */
	NpuDmaBuf fCdtab = {}, fStrtab = {}, fCmdq = {}, fEvtq = {};
	u32 fCmdqProd = 0, fCmdqCons = 0;
	NpuPgLevel *fGctxPgd = nullptr;   /* SSID 0 (global context) */
	bool fGctxCdValid = false;
	NpuDmaBuf fRctxPgd = {};          /* SSID 1 (reserved context): empty root only */

	/* firmware & IPC buffers */
	NpuDmaBuf fBp = {}, fFwVer = {}, fRuntime = {}, fLogCrit = {}, fLogVerb = {}, fShave = {};
	NpuDmaBuf fIpcTx = {}, fIpcRx = {};
	u64 fGlobalNext = 0;
	u32 fReqId = 0;
	u32 fTxSlot = 0;
	u64 fHbLast = 0;
	u32 fHbCount = 0, fHbFail = 0;

	/* firmware header (parsed) */
	u64 fFwBpAddr = 0, fFwVerAddr = 0, fFwRuntimeAddr = 0, fFwRuntimeSize = 0;
	u64 fFwImageSize = 0, fFwEntry = 0, fFwShaveSize = 0;
	char fFwVersion[160] = {};

	/* --- helpers --- */
	void logf(const char *fmt, ...) __printflike(2, 3);
	void setStep(const char *step);
	void setNum(const char *key, u64 v, int bits = 64);

	u32 rv32(u32 off);
	u64 rv64(u32 off);
	void wv32(u32 off, u32 v);
	void wv64(u32 off, u64 v);
	u32 rb32(u32 off);
	u64 rb64(u32 off);
	void wb32(u32 off, u32 v);
	int pollFld(bool regv, u32 off, u32 mask, u32 exp, u32 timeoutUs);

	bool dmaAlloc(NpuDmaBuf *b, u64 size, bool contiguous);
	void dmaFree(NpuDmaBuf *b);
	bool dmaPhys(NpuDmaBuf *b, u64 offset, u64 *phys, u64 *len);
	static void cacheFlush(const void *p, u64 len);

	/* hw (ivpu_hw*.c) */
	int hwInit();
	int wpDrive(bool enable);
	int d0i3Drive(bool enable);
	int hostSsConfigure();
	void idleGenDrive(bool enable);
	int pwrDomainEnable();
	int hostSsAxiEnable();
	int topNocEnable();
	int powerUp();
	int ipReset();
	int powerDown();
	void snoopDisable();
	void tbuMmuEnable();
	void socCpuBoot();

	/* mmu (ivpu_mmu*.c) */
	int mmuCmd(u64 d0, u64 d1);
	int mmuSync();
	int mmuWriteCr0(u32 v);
	int mmuInit();
	void mmuStrtabLink(u32 sid);
	int mmuCdSet(u32 ssid, u64 pgdPhys);
	int mmuInvalidateTlb(u16 ssid);
	NpuPgLevel *pgNew();
	void pgFree(NpuPgLevel *l, int level);
	int pgMapPage(u64 vpu, u64 phys, u64 prot);
	int mapBuf(NpuDmaBuf *b, u64 vpu, bool coherent);
	int allocMapped(NpuDmaBuf *b, u64 size, u64 vpu, bool coherent);
	u64 globalAlloc(u64 size);
	void mmuEvtqDump();

	/* fw / ipc */
	int fwParse();
	void bootParamsSetup();
	int ipcDrain(u32 wantChannel, u32 wantReqId, bool *gotBoot, void *respOut, u32 respLen);
	int waitForReady();
	int jsmHeartbeat(u64 *hb);

	/* flow */
	static void bootThunk(thread_call_param_t p0, thread_call_param_t p1);
	static void hbThunk(thread_call_param_t p0, thread_call_param_t p1);
	void bootWork();
	void hbWork();
	int bootSequence();
	void teardownLocked(const char *why);
	void freeAllBuffers();
};

#endif
