# Proof tables: XeGuC, AuxDim, SimpleHDA against what is installed

STATUS: sections 1-3 complete, 2026-12-23. Every driver source file, header and test of the three projects was read, and every row has a verdict. Some verdicts are "Needs a test"; the tests are listed under "Result". "Inferred" means not checked directly. Sections 4 and 5 were not revisited.

Verdicts: Have it / Port / Not applicable / Needs a test.

Paths used below:
- L = ~/src/xe-src/drm-kmod/drivers/gpu/drm/i915 (base)
- G = ~/hackintosh/src/xegfx-next-20261223/tree/gpu/xkpi/src/i915 (overlay, 0.0.63)
- S = ~/hackintosh/src/xegfx-next-20261223/tree/gpu/xegfx/shim/src
- D = ~/hackintosh/src/h11-rotscale/disp-h11/src/XeGfxDisplay.cpp
- V = ~/hackintosh/src/features2-20261223/vhda-d6-src/VoodooHDA/tranc

## Result

Nothing in the three projects is required. Optional ports, best first:

1. **Dim to half the level instead of 5 %** (AuxDim 77376c2). Visible but cosmetic. In D, XeGfxBacklightHandler::doIntegerSet, inside `if (fSave)`: for gIODisplayBrightnessKey with v == 1 and fUser >= 0, use v = max(kXeGfxMinBacklight, fUser / 2). Compute it from fUser, not fLevel, or a repeated dim halves again. No change at a user level of 10 % or less.
2. **RING_HWSTAM in the GuC save/restore list** (XeGuC :2938). One line in guc_mmio_regset_init, L/gt/uc/intel_guc_ads.c: `ret |= GUC_MMIO_REG_ADD(gt, regset, RING_HWSTAM(base), false);`. It can only matter after a GuC engine reset. No symptom has been seen, and that a reset clears the register here is inferred. Linux Xe sets this register through its engine register list; Linux i915 does not list it.
3. **VoodooHDA hardening** (ideas from SimpleHDA, own code only): limits and null checks in the NodesToPatch parser, and FREE_LOCK without taking the lock first. Neither can be shown to cause a fault today.

Tests, for the user to run:

- Dim step: set the slider to about 60 % and wait for the dim before display sleep. Then `sudo dmesg | grep 'B3: power path'` should show brightness 1, and the screen drops to 5 % rather than 30 %.
- Level after wake and reboot (our own feature, not a port): set 50 %, wait 3 s; `nvram xegfx-disp-bllevel` should show 50 (ASCII 2 or %32). Display off and on must return to 50 %. After the next normal reboot, ioreg property XeGfxBacklight should be 50.
- Efficient frequency: only worth testing if the GPU minimum is ever lowered from 2250 to 800. Then compare debug.xegfx_gt and debug.xegfx_rq in normal use with intel_guc_slpc_set_ignore_eff_freq on and off.
- Balancer/DCC: install kit usb/xegfx-next-20261223 or its successor and compare debug.xegfx_rq with debug.xegfx_slpc_fw 0 and 1.

## Commits read

| Project | Commit | Licence |
|---|---|---|
| rodgod-rr/XeGuC | dca80f90947df3dac035d5885f711d8a3559bb22 | MIT |
| instinct457/AuxDim | 714c5f6d4da9dbd81e49e697cd41daf701c382bf | BSD-3-Clause |
| laobamac/SimpleHDA | 0748ca787d049bc75ef1e4ea46701ddc92f552b4 | none stated, "All rights reserved": ideas may be rewritten, code must not be copied |

Clones: ~/hackintosh/downloads/features2-20261223.

## How our side is tied to the installed version

| Driver | Installed | Source compared | Strength |
|---|---|---|---|
| XeGfx 0.0.61 | sha256 901718fd... | overlays in src/features2-20261223/tree/gpu/xkpi/src/i915 (before the 0.0.62 patch) on ~/src/xe-src/drm-kmod | Proven: the unpatched tree rebuilt to the installed hash |
| XeGfx 0.0.63 (never installed) | - | G | Line numbers below come from this tree. Its intel_gt_pm.c, intel_gt.c, intel_engine_heartbeat.c, xg_i915_pm.c, intel_guc_ct.c, xg_pm.cpp and priv_check equal 0.0.61. intel_guc_submission.c differs by one deregister check, intel_guc_slpc.c by the SLPC switch |
| XeGfxDisplay 0.7.13 | sha256 41c3437b... | src/h11-rotscale/disp-h11 | Binary matches kit h11; the source tree is named by that kit's README, not rebuilt |
| VoodooHDA 3.7.5d6 | sha256 c93368ec... | src/features2-20261223/vhda-d6-src (base plus the kit's eight patches; tree named by the kit's build.sh, not its README) | Binary matches kit vhda-d6; the recreated source was not rebuilt |

## 1. XeGuC

Theirs is src/kern_guc70.cpp unless noted. It patches Apple's Tiger Lake driver at fixed offsets. That driver is not used here: our GPU runs on our own i915 port.

| Item (their line, commit) | Ours | Result | Verdict |
|---|---|---|---|
| Media power gating on, render gating off (:490-498). They report 1200 -> 1450 MHz | L/gt/intel_rc6.c:61-143, 12.70-12.74 branch | Same policy. Live register not read | Have it |
| GuC RC6 (:480-488) | L/gt/intel_rc6.c, same function | Same | Have it |
| SLPC with max = RP0 (:524-571) | G/intel_guc_slpc.c. Live: min 2250, max 2250, rp0 2250 | Ours already asks for the maximum | Have it |
| Ignore efficient frequency = 1 | G/intel_guc_slpc.c:261, false; setter :451-467 | Different, but it can have no effect while min = max = 2250 (inferred) | Needs a test, only if the minimum is lowered |
| Balancer and DCC off | G/intel_guc_slpc.c:371-385, off unless debug.xegfx_slpc_fw = 1 | Linux 4f7fad42aa1a says both should be on for this generation | Not applicable from XeGuC. The Linux change is in usb/xegfx-next-20261223; its gain Needs a test |
| ARAT timer unmask | G/intel_guc_slpc.c:583-592 | Same | Have it |
| Render/compute yield, 100 ms and 50 % | G/intel_guc_submission.c:4742-4768; constants L/gt/uc/intel_guc_fwif.h:320-321 | Same mechanism, same values | Have it |
| Quantum 1 ms, preemption 640 ms (:241-252) | kconfig.mk:21-25, read by our build in tree/gpu/xegfx/harness/score.py:82-99 | Same | Have it |
| 5 s preemption for long compute (797f7cf) | kconfig.mk, 7500 ms, for engines with I915_ENGINE_HAS_RCS_REG_STATE (L/gt/intel_engine_cs.c:527-528) | Ours is longer and also covers the render engine | Have it |
| ADS scheduling policies, promotion time 500000 us (:2964-3080) | L/gt/uc/intel_guc_ads.c:161-177, L/gt/uc/intel_guc_fwif.h:328 | Same default | Have it |
| ADS register save/restore list (:2932-2959) | L/gt/uc/intel_guc_ads.c:375-440 | Same registers, except RING_HWSTAM. Ours writes it at engine setup and resume only (L/gt/intel_engine_cs.c:370-388, G/intel_guc_submission.c:4411) | Port, optional, low value (Result 2) |
| Golden contexts (:3112-3147) | L/gt/uc/intel_guc_ads.c:529-667 | Same purpose | Have it |
| Boot flags: workaround bits 14, 18, 22 (:3055-3072) | L/gt/uc/intel_guc.c:289-344 | Ours sets them by GPU version. Their Windows value 0x00045840 hung after 303 s | Have it |
| Boot flag DISABLE_MULTI_QUEUE (:3063-3075) | not set | In Linux only Xe sets it, and xe_pci.c gives graphics_xelpg (our generation) no multi-queue engines | Not applicable |
| Discard after 5 resets in 10 s (:3232-3257); 120 s task ban (:4080, :4112-4139) | L/gt/intel_reset.c:67-118; ANV marks its contexts non-recoverable (anv_device.c:240) | Ours is stricter: the first guilty hang bans the context. Theirs never bans WindowServer; ours can | Have it, with that difference |
| Engine recovery (g15E7Full, :4613-4760) and its limits (:4974-5042) | G/intel_guc_submission.c:1860-1914, L/gt/intel_reset.c | i915's own reset path does this job | Have it |
| Hang dumps, CAT error analysis, map log (:4225-4600, :4877-4972) | not compared in detail | Diagnostics built around Apple's structures | Not applicable |
| Stop GuC before sleep (6c92f44, :4820-4838) | L/gt/uc/intel_guc.c:677-712 | Same action | Have it |
| Reload GuC before wake (8981411, :4843-4859) | G/intel_gt_pm.c:255-325 | S/xnu/xg_pm.cpp closes the GPU gate before suspend (:135, :79-95) and opens it only after xg_i915_pm_resume returns, so no client runs before the reload | Have it |
| GuC reset on warm reboot (:87-119) | L/gt/uc/intel_uc.c:353, __uc_sanitize | Same action, before every firmware upload | Have it |
| Message deadlines by clock, not loop count (df71791) | G/intel_guc_ct.c:798-826: 10 ms, then 1000 ms, and a ktime stall check | Same idea | Have it |
| Workarounds 0x20A0, 0xE4F4, 0xE48C, 0xE18C (:2752-2765) | L/gt/intel_workarounds.c:2244-2298 | Listed for TGL, RKL, ADL, DG1 (one also DG2), not 12.74. Bit names inferred from addresses | Not applicable |
| Wa_1607297627 (:1653-1708) | L/gt/intel_workarounds.c:2288-2300 | RKL, TGL, ADL-P only | Not applicable |
| Ring, image and stamp fixes (:1307-1523, :1770-1871, :2437-2547, :3148-3620) | none | They repair Apple's ring and context formats, which we do not use | Not applicable |
| Periodic check for lost workaround bits (:2278-2295) | G/intel_gt.c:202-203 verifies at init and resume; the engine check :711-716 is compiled out | Theirs repeats the check. No lost bits have been shown here | Not applicable. Debugging aid only |
| Stuck-context watchdog (ba91518, :5104-5199) | G/intel_engine_heartbeat.c:129-240, 2500 ms | Their stall came from mixing force restore and lite restore. Ours only force-restores (L/gt/intel_lrc.c:1572) and never sets the lite-restore flag (L/gt/uc/intel_guc.c:241-260). Their CHANGELOG 0.2.0-beta.4 reports 0 stalls after making the same choice | Not applicable; real hangs: Have it |
| Force restore, never together with lite restore (0605e3d) | L/gt/intel_lrc.c:1572 | i915's own rule, which theirs copies | Have it |
| Two GuC priority bands (526895e, a433639) | G/intel_guc_submission.c:3665-3675; ANV anv_device.c:246-262; S/fbsd/xg_fd.c:459-471 | XeMTLDriver asks for HIGH for WindowServer and the kernel allows it only for the compositor. Success at run time was not seen in a log | Have it |
| Host queue that holds work until Apple's semaphore is ready, mode 3 FIFO (:3670-4072) | none | Tied to Apple's IGScheduler4 rings and stamps | Not applicable |
| Apple timeout hooks and install code (:5205-5648), kern_start.cpp, XeGuCFirmware.cpp | none | Only load GuC 70 into Apple's driver | Not applicable |
| IccMax readout through MSR 0x150 (:2174-2216) | debug.hphwp.edp shows PL4 and limit reasons | Theirs writes an MSR to ask. Diagnostic only | Not applicable |

Commits that were undecided in the draft:

| Commit | What it does | Ours | Verdict |
|---|---|---|---|
| 1a88f37 | Blames a hang even when HEAD equals TAIL | G/intel_guc_submission.c:1860-1914: guilty needs a started request on a stalled engine; with no active request the ring is replayed from its tail | Have it, by another route |
| 365bf00 | Confirms a not-ready GuC status under forcewake | L/intel_uncore.c __mtl_fw_ranges: 0x9800-0xcfff needs FORCEWAKE_GT, so every read of 0xC000 takes it | Have it |
| f5441e7 | Forcewake and Apple's dpsmKickTimer around each submit | L/intel_uncore.c: 0x1901f0 is listed as "WA to wake GT while triggering H2G". The media doorbell 0x190304 is outside the GT range (:1677). The timer is Apple's | Have it |
| 0e7fb80 | Tolerates refused 0x1001/0x4503 after recovery | G/intel_guc_ct.c:1327-1370, :1534-1555; G/intel_guc_submission.c:2979-2996, :4885-4905: logs an error, no panic | Have it |
| 754eea3 | Self-bypass and interrupt wake in their host queue | none | Not applicable |
| 166750d | Waits up to 2 ms for a closing context | none; same lite-restore cause as the watchdog, and off again by default in their beta.4 | Not applicable |
| 78d936f | GuC priority promotion option, two bands | as "Two GuC priority bands" and "ADS scheduling policies" | Have it |
| 3949173 | No unprefaulted mappings under the queue lock | We do not rewrite batches; the driver also rejects relocations | Not applicable |
| 1d11fb6 | Flushes Apple's stamp slot | We do not use Apple's stamps | Not applicable |
| dca80f9 | Requires boot-arg -wex-tgl-no-posh | WhateverXe is not loaded | Not applicable |

Read: all of src/, tests/ (they check only the parsers and policies), firmware/XeGuCFirmware.cpp, README.md, CHANGELOG.md. Not opened: README.pt-BR.md, zips, the firmware binary.

## 2. AuxDim

Hardware: HP-NOTES.md:268 records the panel's DPCD as `edp_cap 01/00/00`, no VESA AUX backlight, PWM only. debug.xegfx_disp shows at boot that i915 drives PWM ("level 19200, min 452, max 19200"). DPCD 0x340 (Intel's own interface) and the VBT backlight type were not read; L/display/intel_dp_aux_backlight.c would use AUX by itself if the VBT asked for it.

| Item | Ours | Result | Verdict |
|---|---|---|---|
| Brightness over DP AUX, Intel and AMD backends (dde5c96), kern_dpaux.cpp | PWM through XeGfxDisplay; L/display/intel_dp_aux_backlight.c for AUX panels | The panel uses PWM | Not applicable |
| Nits range, floor and curve (kern_policy.hpp:23-98), HDR luminance from EDID (kern_edid.cpp) | percent, 5 % minimum | Built around nits for the AUX register | Not applicable |
| Rewrite the level on wake (b1a6b29, kern_control.cpp powerState) | D:3506-3517, the user level replaces the stale 100 % | Same purpose. NVRAM xegfx-disp-blsave is 1, so it is on | Have it |
| Retries and read-back after a write (kern_control.cpp request) | none | Guards against failed AUX transfers; PWM is a register write | Not applicable |
| Half the level on dim (77376c2, kern_control.cpp dimmedNits) | D:3357 minimum of 5 %; doIntegerSet :3481-3520 passes a value of 1 on and it is clamped to 5 % | Theirs dims to half, ours to 5 %. usb/backlight-boot-20261217/README.md fact 6 logged "5 % then 100 %" before a sleep | Port, optional (Result 1) |
| Panel probe (kern_probe.cpp) | debug.xegfx_disp | Read-only diagnostic | Not applicable |
| Brightness keys, SSDT-BRTKEYS | HP-NOTES.md:1197, keys work natively | Not needed | Not applicable |
| SSDT-PNLF | our display driver publishes the backlight service (D:3575-3630) | Not needed | Not applicable |
| VESA backend, DDC/CI, fades (Docs/ARCHITECTURE.md) | - | Plans only, no code | Not applicable |

Read: all .cpp and .hpp files, Docs/, README.md, CHANGELOG.md, the .dsl and .plist files, build files. Not opened: compiled .aml files. (The draft's list of unread files was wrong: it left out kern_auxdim.cpp, kern_backlight.cpp, the backends and the headers.)

## 3. SimpleHDA

Its VoodooHDA backend is CloverHackyColor/VoodooHDA d9e642d changed by Tools/prepare_voodoo.py. Its other backend is a bundled Apple AppleHDA 600.2. It refuses to run beside an external VoodooHDA.

| Item | Ours | Result | Verdict |
|---|---|---|---|
| Unlock on a failed suspend | V/VoodooHDADevice.cpp after :1265, when mSleepFix is set; default true (:244) | Fixed | Have it |
| Unlock on a failed resume | :1379, when late-probe mode is set; live boot-arg vhda-lateprobe=2 | Fixed while that boot-arg stays | Have it |
| Bounds and null checks for NodesToPatch | :455-575, missing (limits MAX_NODES 100, HDA_MAX_CONNS 32) | The installed plist has one valid entry, so they cannot trigger today | Port, optional hardening, own code |
| Free a lock without taking it first | :997 locks, then frees the held lock | No failure seen here. freePrefPanelMemoryBuf (:5410-5418) also leaves a stale pointer, but nothing calls it | Port, optional hardening, own code |
| DMA through the IOMMU mapper | :2187-2245, not used | No AppleVTD object in ioreg | Not applicable now; needed if VT-d is ever enabled |
| Stop AppleGFXHDA claiming the controller | none | Neither AppleGFXHDA nor AppleHDA is loaded | Not applicable |
| Pin configs and codec wake verbs from AppleALC | V/Parser.cpp:336-388 and :3522-3540; table V/AppleALCPinConfigs.cpp | Same source data. Layout 97 exists for 0x10EC0256 (:4669) but not for 0x10EC0236 (:4592-4608). Our notes call the codec ALC236 (HP-NOTES.md:534; vendor ID not read directly), so the table is skipped silently. Nothing is lost: those verbs only set EAPD, which V/Parser.cpp:2459-2475 does anyway, and live EAPD is 2 on pins 20 and 33 | Have it; no effect with layout 97 |
| Restored AppleHDA and its AppleALC layer (SHDAALC.cpp, prepare_alc.py) | our VoodooHDA fork | Ships Apple binaries; its README says playback, capture, jack switching and sleep/wake "remain unverified" | Not applicable |
| In-memory linking (SHDAMachO.cpp), kext injection (kern_start.cpp), embedded resources (SHDAResources.cpp) | none | Only load its bundled kexts; ours is a normal kext | Not applicable |
| EQ calibration read from NVRAM (kern_start.cpp) | none | Only for Apple's DspFuncLib | Not applicable |
| HAL plug-in redirect and options (SHDAHAL.cpp, SHDAOptions.cpp) | none | Only for its own backends | Not applicable |
| Translated port names (SHDALocalization.cpp:27-294) | fixed English names, V/VoodooHDAEngine.cpp:365-425 | Cosmetic | Not applicable |

Read: all of Sources/, Backends/, Tools/ and README.en.md. Not opened: README.md (Chinese), project files, Apple binaries and the vendored third-party trees.

## 4. XeVP9 (717b5d1e182443258da5bebe6b57624fe834cb74, MIT)

| Item | Ours | Verdict |
|---|---|---|
| Detours, surfaces and buffers in Apple's Tiger Lake video driver (g15vp9.c, vp9quadro.c, vp9buf.c, vp9bloco.c) | Vulkan Video on our own driver | Not applicable |
| Profiles 0 and 2, no 1/3 or 12-bit | vtdirect_vp9.c accepts the same profiles | Already present by source |
| No previous-frame vectors after a key or intra-only frame (vp9lote.cpp:183; libvpx has the same rule) | vtdirect_vp9.c:242 omits it, but Mesa's genX_cmd_video.c:2975-2995 and :3596 copy a zero buffer into the previous-vector buffer after such frames | Probably equivalent (inferred). The Mesa copy was not matched to the installed library. Test: libvpx intra-only vectors, compared by MD5 |

Not read: vp9prob.c, docs/PLANO-VP9-HW.md, most of test/.

## 5. NMTrust: what is not vendor-signed here (static check only)

NMTrust only covers files under /Library/GPUBundles. "No team ID" does not prove that AMFI would refuse a file.

| Group | Items | Covered by NMTrust |
|---|---|---|
| GPU and video libraries, ad-hoc | /Library/GPUBundles/xemtl/*.dylib, XeMTLDriver.bundle | Yes, if each hash is listed |
| Audio plug-ins | ArlDmic.driver (ad-hoc), ParrotAudioPlugin.driver (no team ID) | No |
| HP.app, ad-hoc | claims system-extension.install and camera, contains a camera system extension | No. Likely refused with AMFI on (inferred) |
| Our helpers, ad-hoc | arldmicd, local.hp.coremonitor.helper, hpfnkeysd, micledd | No. No entitlements printed |
| Other tools without a team ID | ridgekeyd, RidgeKeyAgent.app, colima, aldente-lic.helper, CleanMyMac_5_Updater | No |
| Unsigned | sideloadly-daemon, macos-mcp-serve.py (script) | No |

Verdict: plan only. It is a security gain, not speed, and it does not cover the audio plug-ins or HP.app.
