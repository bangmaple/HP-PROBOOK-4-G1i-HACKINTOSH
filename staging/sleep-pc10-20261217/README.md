# sleep-pc10-20261217: get the package below PC2 in sleep (Realtek RP05 CLKREQ#/L1.2 first)

Nothing here is installed. OCXE only, one change per boot, one 30-min battery lid test per change.
Machine: HP ProBook 4 G1i 14, Core Ultra 7 255H (ARL-H), Tahoe 26.7.3, S0ixStandby a69c53c7 (patches 01-08),
boot-args `-s0ixssramen -s0ixl12 -s0ixtcssd3 -s0ixecfilter s0ixecignore=09 xegfxpcipm=3`.

## Where we are (evidence)

Last measured battery sleep (12-17 01:00-01:20, `s0ix-hint-20261216/results/20261217-012040-sleep-cores.txt`):
all 16 cores CC6/CC7 95-99 %, package PC2 7.4 %, PC6/PC8/PC10 0 %, LLC flushed 83 %, ~9 %/h (~5 W).
Required-and-unmet PMC bits (sleep #16, `s0ix-blockers-20261216/results/20261217-0010-decode-sleep16.txt`):
SoC `CPU_C10`, `SPB_PGD0_PG`, `USB3_PLL_OFF`, `MPFPW1/2/3_PLL_OFF`, IOE `TMU_PLL_OFF` (+ fabric/PSF/SBR/AON bits that follow C10).
Not required (decoded masks): CNVI, CSE_D3, USB2_PLL, PCIE_DEEP_PM, TCSS_PG. LTR is met (`PLT_GREATER ok` on SoC and IOE).

## Root cause found for SPB_PG (RP05 = Realtek RTL8168H, chip `mcfg 30`, `IOModel RTL8168H/8111H`)

`-s0ixl12` already sets PCI-PM L1.2 on both ends at the halt (`PCI-PM L1.2 (sleep)`: `00:1c.0 -> 02:00.0 armed`),
yet SPB never gates. Source reading of the installed driver (Mieze RealtekRTL8111, official release 3.0.0 build 3.0.4 =
commit a3dad34, binary a9a99d10, identical to the installed OC/OCXE copies; no local changes to cherry-pick):

* `RealtekRTL8111Hardware.cpp` `setupRTL8111()`: always clears `Config2.ClkReqEn` (bit 7) and `Config5.ASPM_en` (bit 0);
  sets them again only when `tp->aspm` (= `disableASPM` false).
* `hardwareD3Para()` (run by `disableRTL8111()`): clears both bits again and calls `setPCI99_180ExitDriverPara()`,
  which turns off the chip's internal L1-substate engine (`rtl8168_disable_pci_offset_180`: ERI 0x1E2 bit 2) and LTR offset 99.
* `setPowerStateSleepAction()` then only writes D3hot to PMCSR.

So in sleep the NIC is not allowed to deassert CLKREQ#; L1.2 (and the REFCLK/ModPHY PLL shutdown behind it) cannot happen
whatever the link registers say. This also explains why `USB3_PLL_OFF`/`MPFPW*_PLL_OFF` went from met (21:10/21:48 sleeps)
to unmet once `-s0ixl12` was added (sleep #16): an L1.2-enabled lane whose endpoint never releases CLKREQ# keeps the PLL up.
(Speculative link, to be confirmed by step 2.)

Why acpi-opt **C5** (`disableASPM` false) is NOT the fix: (1) it turns ASPM L0s+L1 on while awake
(`setASPMState(kIOPCIELinkCtlASPM)`), the driver's own warning case; (2) the internal L1SS engine is enabled only if the
NIC's L1SS control register was already on at driver start (`org_pci_offset_180 & 3`), and the BIOS leaves it off
(awake pcidump: NIC ctl1 0x10, RP05 ctl1 0), so C5 would still leave ERI 0x1E2 bit 2 off.

Linux reference (`drivers/net/ethernet/realtek/r8169_main.c`, sha 7a971e30 of the copy read 12-17): RTL8168h =
`RTL_GIGA_MAC_VER_46`; `rtl_hw_aspm_clkreq_enable(true)` sets `Config5 ASPM_en`, `Config2 ClkReqEn`, MAC OCP 0xE094
high byte 0 ("reset ephy tx/rx disable timer") and 0xE092 low byte = BIT(2) ("chip can trigger L1.2"). Linux keeps L1
disabled on the link unless the vendor sets MAC OCP 0xC0B2 & 0xf ("ASPM safe"), but keeps ClkReqEn on.

## The fix staged: RealtekRTL8111 3.0.4 + HP patch 01 (`-rtlsleepl12`)

`src/01-rtl8111-sleep-l12.patch` (2 files, +~70 lines). Only with boot-arg `-rtlsleepl12` and only on CFG_METHOD_29/30 (8168H):
* in `setPowerStateSleepAction`, right before the D3hot write and only if the NIC is still in D0: save, then set
  `Config5 ASPM_en`, `Config2 ClkReqEn`, MAC OCP 0xE094 high byte 0, 0xE092 low byte BIT2, ERI 0x1E2 bit 2 (the Linux
  r8169 writes + the vendor driver's offset-180 enable for this chip). LnkCtl ASPM stays off: the link only enters
  PCI-PM L1 (D3hot) and S0ixStandby `-s0ixl12` allows L1.2 there.
* in `setPowerStateWakeAction`, after the D0 write + 10 ms: restore the five saved values. Awake behaviour is unchanged.
* Always (read-only): ioreg property `HP sleep L1.2` = on/off, mcfg, and MAC OCP 0xC0B2 (vendor "ASPM safe" flag).
  Kernel log: `RTL8111: sleep L1.2 armed (...)` / `restored after wake`.

Build: `src/Makefile.rtl8111` (plain clang + MacKernelSDK 3f75008; no Xcode on this Mac), official 3.0.4 Info.plist
(byte-identical to the installed one). Two clean builds and a build from a fresh copy of a3dad34 + `patch -p1` give
`836935394b86aaa8ff59b23d3b40e66aa3c712780204314ca01ceb6a737f0019`. The unpatched clang build has the same 476 imports
as the official Xcode binary; the patch adds one import, `_PE_parse_boot_argn` (resolves via kpi.bsd/iokit, as ArlDmic
already loads with the same dependency set). Rebuild:
```
cp -R <RTL8111_driver_for_OS_X @ a3dad34> t && (cd t && patch -p1 < .../src/01-rtl8111-sleep-l12.patch)
make -f src/Makefile.rtl8111 SRC=t OUT=<fresh dir> PLIST=src/official-3.0.4-Info.plist
```
Risk: this binary comes from a different toolchain than Mieze's Xcode build, hence step 1 (kext alone, no flag).
Worst case of `-rtlsleepl12`: Ethernet dead after wake (wrong restore) -> unplug/replug or reboot; kill switch below.

## Steps (OCXE, one per boot; run from this folder)

Test for every step: cool machine, on battery, Ethernet cable OUT, nothing on USB-C, idle 10 min, then
`zsh sleep-test.sh before <step>`, close the lid 30 min, open, log in, within 10 min `zsh sleep-test.sh after <step>`.

| Step | Change | Expected readout (`sleep-test.sh after`) |
|---|---|---|
| 0 | none (baseline of the current boot) | First battery test since 02:00 with firmware D3C present (`TCSQ 0x0f`): `TCSS D3cold last sleep` must say D3C._OFF/_ON ran. Expect IOE `TMU_PLL_OFF` (and BCLK/D2D PLL) to leave the unmet list. If TCSS D3cold did not run, nothing else below changes that |
| 1 | `bash install-sleep-pc10.sh rtl hp2` (after C0/C1 below) | Behaviour identical to step 0. Check `status` shows `HP sleep L1.2 = off; mcfg 30; vendor ASPM-safe 0xC0B2 0x....`, Ethernet works (plug, ping router, 1 GB copy). Note the 0xC0B2 value |
| 2 | `bash install-sleep-pc10.sh add -rtlsleepl12` | Log `RTL8111: sleep L1.2 armed (cfg2 0x..->0x8., cfg5 ..->..|1, ...)`, then `restored after wake`. `SPB_PGD0_PG_STS` gone from the unmet list (Key status `SPB_PG ok`), `PCIE_DEEP_PM ok`, `USB3_PLL_OFF` / `MPFPW*_PLL_OFF` met again. Ethernet must work after the wake (plug cable after wake; once also sleep WITH the cable in and check link comes back) |
| C | `bash install-sleep-pc10.sh add cstates=330` | Expected: no change in halt per-core residency or unmet bits (see section above). Kill switch `del cstates=330` |
| 3 | only if step 2 shows SPB_PG still NO: `bash install-sleep-pc10.sh del -s0ixl12` (keep `-rtlsleepl12`) | A/B: CLKREQ# + PCI-PM L1 without L1.2. If the PLLs go off but SPB stays NO, L1.2 entry itself fails (then try `add -s0ixl12` back + S0ixStandby `-s0ixclkpm`) |

Success for this kit = SPB_PG and the USB3/MPFPW PLL bits met, drain below ~9 %/h. PC6/PC10 will move only when
`CPU_C10` moves (see below); S0i2.x residency needs both.

## Step 0 result and the core C-state question (added 12-17 ~04:3x)

Step 0 (`results/20261217-041846-step0,-after.txt`, battery, only 2 min sleep): TCSS D3cold ran (`TCSQ 0x3f`, 2 halts in
D3cold) but TMU_PLL_OFF, TCSS_PG, SPB_PG, USB3/MPFPW PLLs, CPU_C10 (SoC+IOE) all still NO; package PC2 0 % in the halt.
So TCSS D3cold alone does not release the IOE PLL; the whole fabric stays up.

Hypothesis checked: "cores never request C10 because the Ice Lake XCPM table uses hints ARL does not list (0x10/0x31/0x33/0x50)".
Evidence from the 25G342 kernel (`/System/Library/Kernels/kernel`, `otool -tV`):
* **Boot core in the Deep Idle halt** (`_xcpm_cpu_halt`, ffffff8000402c20..2e12): walks `xcpm_cstate_table` from entry 0 and
  takes the FIRST entry whose enable word (+8) is set, then `MONITOR` + `MWAIT EAX=entry.hint(+4), ECX=1`. Entry 0 of the ICL
  table is C10 0x60 (table order from nmi-panic-20261217 README), so the halt already asks for **0x60**. Fits CC7 99 % (ARL
  P-cores count C10 in core C7) and `deep_idle_last_stats CC7:99%`.
* **Other cores during the halt** (`_xcpm_idle`, ffffff80004025b8..2605): same table, deepest-first, takes the first enabled
  entry whose residency threshold (+0x10) <= the predicted idle time. In Deep Idle every non-boot CPU's timers are migrated
  to CPU 0 (`timer_queue_migrate_cpu`) and CPU 0 is halted, so the predicted idle is long and they also pick **0x60**.
  The unlisted hints are only chosen for short/medium predicted idles, i.e. while awake.
* Independent hardware evidence: the 12-16 21:0x sleep with `-s0ixidleoff` (all other CPUs offlined via
  `xcpm_exit_halt_to_off`) gave the same package result (PC2 7.3 %, PC6+ 0). Taking the other cores out entirely did not
  unlock PC6, so their MWAIT hint is not what holds the package.

Conclusions:
1. **cstates=330 will most likely NOT change the sleep readout**: it keeps C10 (bit 8) and C8, so entry 0 stays 0x60 for the
   halt and long idles. It only removes C3/C7/C7s/C9 for short awake idles (NMI/IPI question and awake power). It is
   still a cheap, reversible boot-arg A/B, so it is staged as step C. Expected after a sleep: per-core residency and the
   unmet-bit list unchanged; awake idle `PC2/PC6/PC10` may shift slightly. If the sleep readout DOES change, the
   "unsupported hint" theory is right and this section is wrong.
2. **No S0ixStandby "MWAIT 0x60 on every CPU" patch**: XCPM already issues 0x60 on every CPU in the halt (above) and the
   idleoff run already removed the other cores; a private MWAIT loop would add wake risk (12-16 22:09 NMI panic) for no
   expected gain. Not built.
3. The package gate is not core-side. With all cores in CC6/CC7 (C10 requested) and PC2 ~0 in the halt, something in the
   uncore/SoC denies package C-states. Candidates still open: RP05 CLKREQ# (step 2), the IOE (TMU PLL stays on even in
   TCSS D3cold), display/GT uncore (DC9 latched, `dmc 0`).

Order now (one per boot): step 1 (`rtl`) -> step 2 (`add -rtlsleepl12`) -> step C (`add cstates=330`, can also go first:
it is independent of the NIC). If cstates=330 is already added by the nmi-panic kit (`zsh install.sh cstates conform`),
skip step C here (`add` reports "already there"). Use a >= 20-min sleep: a 2-min test is mostly wake/entry time
(IA_C0_ANY 27 % of the window in step 0).

## Hardware failure of hp1 (12-17 04:26) and what is staged now

Boot 04:26 (OCXE) ran hp1 83693539 + `-rtlsleepl12` **and** `cstates=330` (two changes in one boot). No sleep happened.
Link came up 1000baseT, en0 counted rx 10536 / tx 2722 packets, but DHCP INIT-REBOOT/INIT got no reply and
"ARP detect router got no response" from the first second -> 169.254 self-assigned. MAC is consistent
(ifconfig == IOMACAddress == the ROM value; checked by equality, not printed). The kernel log does not keep the
driver's IOLog lines, so whether the sleep action ever ran is not visible (it should not have: no sleep).
The coordinator put the official a9a99d10 back and removed `-rtlsleepl12` (copy of hp1 in `patched-removed-042838/`).

Static comparison, unpatched source built with our toolchain (`variants/base`, 619cf602) vs the official binary:
* same 476 imports, same 252-slot `RTL8111` vtable symbol for symbol, same `__DATA,__const` size (4784), no SSE/AVX
  use in either, same stack-protector sites; TX-path field offsets match (`outputStart` differences are register allocation).
* `-DKERNEL_PRIVATE -DDRIVER_PRIVATE` make no difference (objects byte-identical without them).
* Compile flags match Mieze's Xcode Release target (-Os, -mkernel, -fapple-kext, no RTTI/exceptions, gnu++17, prefix header).
  Only the compiler differs: Apple clang 21 (Command Line Tools) vs Xcode 16.2's clang. Xcode is not installed, so a
  byte-identical rebuild is not possible here. -Wall/-Wuninitialized shows no UB-type warnings.
* So no build defect was found statically. Root cause of the 04:26 failure is **unproven**: (a) compiler codegen,
  (b) hp1's one start-time register access (MAC OCP 0xC0B2 read in `initRTL8111`, which Linux r8169 also does at probe),
  (c) `cstates=330` (same boot), or (d) the network itself.

Staged to separate them (one per boot, Ethernet plugged, check `ifconfig en0` gets a 192.168.x address and ping the router):
| Boot | Change | Tells |
|---|---|---|
| C0 | official kext (now in OCXE) with `cstates=330` still set | DHCP OK -> cstates and the network are fine. DHCP fails -> not our kext: remove `cstates=330` next |
| C1 | `bash install-sleep-pc10.sh rtl base` (UNPATCHED source, our clang build) | DHCP fails -> toolchain codegen is the cause: stop the kext route (rollback) |
| C2 | `bash install-sleep-pc10.sh rtl hp2` (patch without any start-time register access) | Same runtime as C1 until the first sleep. DHCP fails here but not in C1 -> the patch's start code (boot-arg parse + property) |
| C3 | `bash install-sleep-pc10.sh add -rtlsleepl12`, then the step-2 sleep test | as step 2 above; also check DHCP renews after wake |

hp2 = `src/02-rtl8111-sleep-l12-hp2.patch` (72a26db2, two builds identical): hp1 minus the 0xC0B2 read;
the ioreg property now reads `on/off; mcfg 30; hp2`. The installer refuses `add -rtlsleepl12` unless hp2 is installed.

## Long battery sleep result (05:49-09:29, hp2 + -rtlsleepl12 + cstates=330) and next step

`results/20261217-092921-step0-after.txt` (labelled step 0): 3 h 40 min, 100 -> 76 % = ~6.5 %/h (was ~9 %/h).
**SPB_PG ok, PCIE_DEEP_PM ok, USB3_PLL_OFF ok, MPFPW*_PLL_OFF ok** (all NO before): the RP05 CLKREQ#/L1.2 fix works.
Package PC2 11.5 %, PC6/PC10 0, LLC flushed 97 %, cores CC6/CC7 > 98 %, S0i2.x 0 ms.

Remaining required-and-unmet bits (decoded masks), ranked:
1. **SoC `CPU_C10_REQ` + `IOE_COND_MET_S02I2_x`**: the package never reaches C10 and the IOE die never reports ready.
   Every other SoC bit left is fabric that follows these two: AON3/4, FABRIC/PCIFAB PLL, PSF*/SBR*, PM_SYNC, EA,
   PMC_IDLE_FB_OCP. LSX_Wake4-7 only counts for S0i2.1/2.2.
2. **IOE `TMU_PLL_OFF`** (plus BCLK/D2D PLL and the IOE D2D/PSF/SBR gates). TCSS D3cold is requested AND acknowledged
   at every halt (`TCSQ 0x3f`: TD3C 1, TACK 1, DPOF 0; 17/17 halts), yet the TMU PLL stays on. No USB4/TBT DMA
   (00:0d.2/0d.3) or TBT root ports are enumerated, so there is nothing left for macOS to put in D3. No lever is known
   yet; this is the likely reason IOE_COND_MET stays NO.
3. **Not required in any enabled substate, so not worth a change**: CNVI_PG/CNVI_V1P05, CSE_D3, USB2_PLL_OFF, TCSS_PG.
   The Wi-Fi function is in D3 at the sleep action (`0x000b`). A GO or listener keeping CNVi powered does not block
   S0i2.0 here. HECI 00:16.0 is in D3; CSE_PG/CSE_VNN are met.

### Cost of the fix: slower NIC resume (to verify)
pmset log, every wake since the fix: `PXSX driver is slow (SetState to 2) (2000 ms)` (PXSX = the RP05 endpoint) and
`en0 DidChangeState to 1` 3.6-4.2 s. Before the fix the en0 delay was 0.55-0.73 s and there was no PXSX entry.
The exact 2000 ms looks like an IOPCIFamily wait for the endpoint to answer after the link left PCI-PM L1.2. The halt
snapshot of 02:00.0 reads 0xffffffff, which is expected because controller B is power-gated at that point. This adds
about 5 s per wake, dark wakes included (about 85 s over the 3 h 40 min). That is small next to the saving, but
whether the NIC works after wake is still unproven. Linux keeps L1/L1.2 off on this chip unless the vendor sets MAC OCP
0xC0B2, and here it reads 0x0000 (HP did not validate L1.2).
Check after a wake, with no DHCP needed: `ping6 -c 2 ff02::1%en0` must get replies.

### Next single change: step D = `bash install-sleep-pc10.sh del -s0ixl12` (keep `-rtlsleepl12`)
CLKREQ# enabled in D3hot, PCI-PM L1 only, no L1.2. It answers two questions in one boot:
* Does SPB_PG need L1.2, or is CLKREQ# release enough? Expect SPB_PG/PCIE_DEEP_PM/USB3/MPFPW to stay ok. If they
  go back to NO, L1.2 is required and the resume cost stays.
* Does the PXSX 2000 ms / en0 ~4 s resume delay go away?
Kill switch: `add -s0ixl12` (the previous, measured state). Test: >= 30 min on battery, then `zsh sleep-test.sh after D`,
`ping6 -c 2 ff02::1%en0`, and `pmset -g log | grep -E "PXSX|en0 driver" | tail -3`.

## CPU_C10 and IOE TMU_PLL: research (12-17) and the next steps E/F/G

### What Linux does on Arrow Lake-H (mainline `drivers/platform/x86/intel/pmc`, copies in `~/hackintosh/downloads/linux-pmc-20261217`)
* `arl.c` `arl_h_core_init`/`arl_h_resume`: puts NPU 0x7d1d and GNA 0x774c in D3 "so that they do not block Package C
  entry". **Here both are already D3** at the halt (00:0b.0, 00:08.0).
* `core.c` `pmc_core_suspend`: **`ltr_ignore_all_suspend = true` by default**. It sets LTR_IGNORE to every IP on EVERY
  PMC (SoC-M and the **IOE PMC**) for s2idle, then un-ignores ME (index 6), and restores everything at resume.
  `cnl_suspend` also ignores GBE (index 3). macOS has no equivalent. S0ixStandby could only do it for the SoC PMC
  (`s0ixltrignore`), and nothing read the IOE PMC's LTR registers.
* Meteor Lake field reports, as close to ARL-H as we have: one gets **S0i2.2 93 %** after LTR-ignore of SOUTHPORT_B, GBE,
  ME, IOE_PMC (SoC index 25) and PMC1 (IOE) SOUTHPORT_D, plus Platform Debug Consent/PMC debug off
  (blog.fsck.com 2026-03-30). A ThinkPad P1 G7 still has the IOE PMC1 TMU/BCLK/D2D/FABRIC PLLs unmet, our exact
  signature, and blames the IOE not power-gating (feeditout.com).
* i915 `get_allowed_dc_mask`: "DC9 has a separate HW flow from the rest of the DC states, **not depending on the DMC
  firmware**. It's needed by system suspend/resume, so allow it unconditionally." So the missing `mtl_dmc.bin` does not
  block sleep. Our read-back shows DC9 latched (`dc 0x00300008`) and 00:02.0 in D3. DMC matters only for awake DC5/DC6.
* i915 `intel_tc.c` (xelpdp): a Type-C PHY in legacy (HDMI) or DP-alt mode holds `XELPDP_PORT_BUF_CTL1.TCSS_POWER_REQUEST`
  and a TC-cold block while connected. Hypothesis for the TMU PLL: XeGfx might leave a TCSS power request or TC-cold
  block on the HDMI/Type-C port across suspend. Not checkable from userland. Hand-off to XeGfx: log PORT_BUF_CTL1 of
  every TC port at `suspend_late`. All tests here run with nothing on HDMI or USB-C.

### Checked on this machine (read-only, last sleep)
Ruled out as CPU_C10/TMU blockers: NPU/GNA/DTT/PMT D3; no IPU (no 00:05.0); NVMe 01:00.0 D3 with L1.2; only two root
ports (RP05 now gated, RP09 L1.2); xHCI, TCSS xHCI, LPSS, ACE, ISH D3/PG; GT idle (PKG_GT_C0_ANY 0.1 %), 00:02.0 D3, DC9;
cores ask for C10 (kernel disassembly, earlier section); TCSS D3cold acked; no TBT DMA or TraceHub function enumerated;
SoC LTR: no IP has a requirement at the halt.
**Unread until now: the IOE PMC's per-IP LTRs and LTR_IGNORE.** That is exactly what Linux ignores and what the MTL report needed.

### Staged
`variants/s0ix-09/S0ixStandby.kext` **36c30a9c** = a69c53c7 (patches 01-08, installed) + **patch 09**
(`src/09-s0ixstandby-ioe-ltr.patch`, S0ixArl.cpp/S0ixStandby.cpp/.hpp). Fresh copy + patch builds the same sha twice;
imports identical to a69c53c7; the unpatched copy rebuilds a69c53c7.
* Always, with `-s0ixpcidump` (already set): reads the IOE PMC LTR block at the halt (MMIO reads only) and publishes
  `IOE PMC LTR at halt (IPs with a requirement)`.
* Opt-in `s0ixioeltrignore=N`: IOE LTR_IGNORE |= N at the sleep action, restored at the wake action
  (`IOE LTR ignore`, `IOE LTR ignore last sleep`). Mask clipped to 24 IPs.

| Step | Command (one per boot) | Expect | Kill switch |
|---|---|---|---|
| E | `bash install-sleep-pc10.sh s0ix` | Same sleep as now plus the new property. If an IOE IP shows `req` (e.g. SOUTHPORT_D, XHCI, ME), that IP holds IOE_COND_MET | `s0ix-off` |
| F | `add s0ixltrignore=0x3ffffbf` (SoC: all IPs except ME, as Linux) | Low expectation (no SoC IP had a requirement). Any S0i2.x ms or PC6 > 0 is a win | `del s0ixltrignore=0x3ffffbf` |
| G | `add s0ixioeltrignore=0xffffff` (IOE: all IPs, as Linux) | IOE `TMU_PLL_OFF`/`IOE_COND_MET` turn ok, PC6/PC10 > 0, S0i2.x > 0 | `del s0ixioeltrignore=0xffffff` |
Risks: an ignored LTR lets the platform go deeper than a device asked for. Linux does the same in every s2idle. Watch
for lost USB/Ethernet/audio data right at wake. With F and G set, boot-args reach 917 bytes (limit < 1000).
If G does not move IOE_COND_MET, the next lead is the XeGfx TCSS power request above (hand-off), then a BIOS
setting (Type-C/USB4 or Thunderbolt options, if HP exposes them).

## ELAN fingerprint lead (ZBook 8 G1i forum report) - checked 12-17

* Device: `ELAN:ARM-M4@14300000` = 04f3:0ca3 (ELAN Match-on-Chip, vendor class 0xff) on SoC xHCI HS04, full speed.
  Our fingerprint reader. No kext binds it. User clients: `ridgekeyd` (RidgeKey 1.1.2 / libfprint elanmoc, root
  daemon, pid 288) and also Google Chrome. ridgekeyd reopens the sensor after every full wake
  ("wake: reopening the sensor in 1000 ms").
* The ZBook report (HP forum, Windows): with fingerprints enrolled, the WBF driver keeps the sensor in an active power
  state during Modern Standby. Workarounds there: disable its wake or delete the prints; an HP/ELAN firmware/driver fix
  was "in validation" for Q4 2025. That mechanism is the OS keeping the device out of USB suspend.
* Here, at every halt the SoC xHCI is **D3 and power-gated** (`XHCI_D3 ok`, `XHCI_PG ok`). So all its USB2 ports,
  HS04 included, are necessarily suspended, and an open user-space handle cannot keep the device active. The sensor
  can't hold the xHCI or the fabric awake.
* `USB2_PLL_OFF` is NO, but it is **not required** in any enabled substate (decoded masks). It is a SoC PHY clock, not
  a CPU condition, so it cannot keep `CPU_C10` from asserting. Nothing to fix at the PMC level, and no U3 or
  selective-suspend shim is needed: the port is already in suspend under a gated controller.
* What remains possible: the sensor's own current while USB-suspended (its firmware), which the PMC can't see.
  Optional drain A/B (step H, no install, fingerprint unavailable during that one test):
  `sudo launchctl bootout system /Library/LaunchDaemons/io.github.labrouss.ridgekey.plist`, quit Chrome, do the
  30-min battery sleep test, then `sudo launchctl bootstrap system /Library/LaunchDaemons/io.github.labrouss.ridgekey.plist`
  and check fingerprint sudo works. Compare %/h with the previous run in the same configuration. Only a clearly lower
  drain would justify more work. HP BIOS or ELAN firmware updates are the real fix on Windows.

## Not staged, and why

* **PMC LTR ignore** (Linux `pmc_core ltr_ignore`, S0ixStandby `s0ixltrignore=`): the LTR requirement is met at the halt
  (`PLT_GREATER ok`, SOC and IOE); ignoring LTR cannot clear a power-gate/PLL bit. Keep for later only if a decode shows
  LTR unmet.
* **USB2 PHY / CNVi / CSE / PCIE_DEEP_PM**: decoded as not required for S0i2.0-2.2.
* **xHCI**: `XHCI_PG`/`XHCI_D3` met at the halt; USB3 PLL is the ModPHY lane PLL (see step 2), not the xHCI.
* **CPU_C10 / package stuck at PC2**: still unexplained (core hints ruled out, see section above). Known: GPU D3 + DC9 latched
  (xegfxpcipm=3), cores CC6/CC7 99 %, 0xE2 limit C10, LTR met, LLC flushed 83 % but PC6 0. The IOE
  `IOE_COND_MET_S02I2_x` and TCSS/TMU PLL bits are the leading suspects (IOE die not ready -> package not allowed past PC2);
  step 0 tests exactly that. If PC6 stays 0 with TMU/SPB/PLLs met, the next diagnostic is the package C-state
  "blocker" counters across the halt, not another guess.

## Rollback

* Flag only: `bash install-sleep-pc10.sh del -rtlsleepl12`, reboot.
* Everything: `bash install-sleep-pc10.sh rollback` (official RealtekRTL8111 a9a99d10 back from
  `~/hackintosh/backups/sleep-pc10-20261217/` or from `~/hackintosh/downloads/official-releases-20261216/`, flag removed).
  `-s0ixl12` is untouched by rollback (re-add with `add -s0ixl12` if step 3 removed it).
* Or boot the OC (HP) profile: it has the official kext and only the basic S0ix flags (`-s0ixd3 -s0ixnogpureset -s0ixwifipm`).

Installer tested on a scratch copy of the OCXE config + kext: status -> add (refused before rtl) -> rtl -> add/add again ->
del/add -s0ixl12 -> bad arg refused -> rollback; kext sha back to a9a99d10, same boot-arg set (order of -s0ixl12 may move
to the end), ocvalidate "No issues found" at each step. Backups: config before each change; the official kext before the swap.

## Files

`RealtekRTL8111.kext` (83693539), `src/` (patch, Makefile, official Info.plist), `install-sleep-pc10.sh`, `sleep-test.sh`,
`tools/arl-req-decode.py` + `S0ixArlTables.h` (copied from s0ix-blockers-20261216, read-only), `results/`, `SHA256SUMS`.
Source copies: `~/hackintosh/src/sleep-pc10/{rtl8111-base,rtl8111-hp}`; downloads (untrusted, read only):
`~/hackintosh/downloads/rtl8111-src-20261217` (git a3dad34), `~/hackintosh/downloads/linux-r8169-20261217`.
