# Sleep Strategies for a Hackintosh Whose GPU Driver Cannot Suspend (HP ProBook 4 G1i, Arc 140T / XeGfx 0.0.44, S0ix-only firmware)

Status as of 2026-12-14. Target: Core Ultra 7 255H (Arrow Lake-H), macOS Tahoe 26.7.3, OpenCore 1.0.8, XeGfx 0.0.44 (`XeGfxFramebuffer::setPowerState` is a no-op), and firmware with only S0 Low Power Idle (no S3).

Local context, from the project's own files and not re-verified online:
- `/Users/bangmaple/hackintosh/HP-NOTES.md`, "Sleep decision (2026-12-14)", records these points:
  - The only reported working Arrow Lake S0ix + Xe acceleration setup is a Fromnowon ThinkBook 14 G7+ (285H). It uses a private XeGfx PM layer (`xg_i915_pm.c`, a sleep gate) that is not in public WTLIntelGfx 0.0.44–0.0.48.
  - The E16, MotoBook, samwu07 MTL and ThinkBook 16+ projects all have sleep off or untested.
  - Polling-mode VoodooI2C cannot wake the machine.
  - The current decision is `pmset sleep 0 / hibernatemode 0 / disablesleep 1` with display sleep only.
- I could not find the Fromnowon ThinkBook claim on the public web with WebSearch. Treat it as unverified by this pass.

## Q1. How do other third-party GPU driver stacks handle sleep and lid close?

### Takeaway
No public third-party Intel Xe-LPG/Xe2 driver for macOS (XeGfx/WTLIntelGfx, WhateverXe-b00t0x) has verified sleep on Meteor Lake or Arrow Lake.

The only stacks with working sleep on S0ix-only laptops are WhateverXe (Tiger/Alder/Raptor Lake) and NootedGreen (Alder/Raptor Lake). Both work by keeping Apple's TGL framebuffer and its native sleep path, then patching display-power-well and DC-state handling. Where the display engine stays powered through Deep Idle, the result is a shallow "sleep" that draws watts, not milliwatts. NootedRed (AMD) has no documented sleep support and has community reports of black screens on wake.

### Cited Findings
**S0ixStandby compatibility**
- S0ixStandby (pre-release, about 0.8–0.10) makes macOS sleep in XNU's Deep Idle (S0) path and supplies the LPS0 `_DSM` Modern Standby calls. It targets Intel laptops with an ACPI LPS0 device (`PNP0D80`); AMD is unsupported. — [S0ixStandby README](https://github.com/labrouss/S0ixStandby)
- The README calls the LPS0 `_DSM` to turn the display off before the CPU halts and on after wake. It resets a Gen11/12 iGPU at wake if the GPU kept state. It relies on WhateverXe, whose acceleration "survives sleep on Tiger, Alder, and Raptor Lake Iris Xe." Arrow Lake, Meteor Lake, Lunar Lake, Arc, XeGfx and UEFIGraphicsFB are not mentioned. — [S0ixStandby README](https://github.com/labrouss/S0ixStandby)
- PLATFORMS.md lists only Kaby Lake R, Tiger Lake, Alder Lake-P and Raptor Lake-U/H machines. No Meteor, Arrow or Lunar Lake entries appear, and no framebuffer-only or unaccelerated configurations. — [PLATFORMS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/PLATFORMS.md)
- A GitHub issue search of S0ixStandby for "Arrow", "XeGfx", "UEFIGraphicsFB" and "Lunar" returned 0 issues. "Meteor" matched only an HPET fix PR (#11), not a Meteor Lake report. — GitHub search API, 2026-12-14 (repo [labrouss/S0ixStandby](https://github.com/labrouss/S0ixStandby))

**WhateverXe**
- WhateverXe (b00t0x) is a Lilu plugin derived from WhateverGreen. Its wiki says "System sleep/wake support is experimental." It is tested only on MiniBook X N100/U300. Under "No support planned" it lists "Xe-LPG, including Meteor Lake integrated graphics" and "Xe2 and later graphics architectures." — [WhateverXe wiki](https://github.com/b00t0x/WhateverXe/wiki)
- WhateverXe machines that reach real S0ix with acceleration are all TGL/ADL/RPL:
  - ThinkBook 14 G6 (RPL-H, WhateverXe 0.8.6): "SLP_S0 99.4 %, S0i3.0 97 %", about 70–90 mW over an 11 h 20 min battery sleep.
  - HP EliteBook 840 G8 (TGL): about 0.25 W, 0.2–0.6 %/h drain.
  - Kaby Lake R with Apple's native graphics: about 4.4 %/h because the package stays in PC3.
  — [PLATFORMS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/PLATFORMS.md); [README](https://github.com/labrouss/S0ixStandby)
- On ADL/RPL, the setup requires "a WhateverXe build that releases the display power wells for sleep (`PWR_WELL_CTL1/2` → 0, DC9)." The guide says "Two independent fixes are needed before the package leaves PC2; each alone isn't enough." — [SETUP.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/SETUP.md)
- Known WhateverXe framebuffer problems on TGL:
  - Hang on re-sleep after a long dark wake.
  - Panel stays dark after wake if HDMI is connected.
  - GPU stalls even without sleep on 0.8.6/0.8.7.
  — [LIMITATIONS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/LIMITATIONS.md)

**NootedGreen (closest analogue to a driver with a broken suspend path)**
- Dell Latitude 7430 (ADL-P, S0ix-only firmware, Tahoe 26.7.1), issue #1:
  - What looked like a hang at Deep Idle entry was a kernel panic about 7 s in, in the TGL framebuffer's `AppleIntelBaseController::hwSaveNVRAM`. That function calls a platform-expert vtable slot that is reserved on Tahoe.
  - powerd logged "Some drivers failed to handle setPowerState" for IGPU, NVMe, XHCI and VoodooI2C.
  - Fix: a local NootedGreen build that skips `hwSaveNVRAM`, plus BIOS C-States enabled and `-s0ixnogpureset`.
  - Result: Deep Idle works (sleep type 7, DSM entry/exit OK, display and input return). It is shallow: PC10 0 %, SLP_S0 0, "display pipe stays powered because DC9 had to be blocked for wake to work", and it draws about 7 W.
  - With DC9 allowed, PC10 reached 91 % but wake broke.
  - Lid open didn't wake the machine; the power button did.
  — [S0ixStandby issue #1](https://github.com/labrouss/S0ixStandby/issues/1)
- ThinkPad E16 Gen 3 (RPL-H, NootedGreen), issue #7:
  - Before the display fixes, every halt was "PC3 99 %" with about 3 W uncore and about 3.5–4 W whole system. "The PC3 floor was the display, plus the NVMe drives."
  - After the reporter forced DC6 with eDP off and all power wells except PW1 released: PC10 99 % and 1.70 W whole system over a 64-min lid-closed battery sleep. SLP_S0 was still 0.
  - Linux s2idle on the same machine: 0.78 W.
  - The panel came back "backlit and black" until the eDP modeset was replayed.
  — [S0ixStandby issue #7](https://github.com/labrouss/S0ixStandby/issues/7)

**NootedRed (AMD)**
- The NootedRed README does not mention sleep/wake. Its only known-issue note is "There will be crashes here and there." The GitHub repo was archived 2026-11-15 and moved to git.chefkiss.dev. — [NootedRed GitHub](https://github.com/ChefKissInc/NootedRed)
- A user on NootedRed v0.8.10 (Legion 5 Pro 2021) reports a black screen on sleep that never recovers, though keyboard sounds still play. — [AMD-OSX forum](https://forum.amd-osx.com/posts/44617/)
- On an Ideapad Flex 5 (Ryzen 5700U), sleep broke again after an OpenCore 1.0.6 and kext update, and USB mapping did not fix it. — [AMD-OSX forum](https://forum.amd-osx.com/posts/43683)

**Other drivers**
- ArcXe (ctytech) is a discrete Arc A750 driver for macOS 26. Its release notes found here did not cover sleep. — [ctytech/arcxe releases](https://github.com/ctytech/arcxe/releases)

### Inferences
- Classification, from the sources above:
  - **Proper S0ix with GPU low-power**: WhateverXe on TGL/ADL/RPL, which releases power wells and enters DC9/DC6.
  - **Deep Idle with GPU/display left powered**: NootedGreen 7430, which blocks DC9 and draws about 7 W. E16 before its fixes was similar, PC3 at about 3.5–4 W.
  - **Display-off only (no sleep)**: the current ProBook decision, and per HP-NOTES the other Arrow/Meteor Lake XeGfx laptop projects.
  - **Hibernation**: none of the third-party GPU stacks has a documented working setup.
- XeGfx 0.0.44 does not use Apple's TGL framebuffer at all; it is its own framebuffer with a no-op `setPowerState`. So the WhateverXe/NootedGreen fixes (DC9/DC6 power-well release inside Apple's sleep path) have no hook to attach to. Any GPU low-power at sleep would have to be added inside XeGfx itself, as the private Fromnowon `xg_i915_pm.c` reportedly does.

### Gaps
- I could not publicly confirm the Fromnowon ThinkBook 14 G7+ Arrow Lake sleep implementation.
- I found no public Meteor, Arrow or Lunar Lake macOS sleep report with any GPU driver.
- I found no sleep data for ArcXe or for NVIDIA web-driver successors (none relevant for an iGPU-only laptop).

## Q2. Is "display-off fake sleep" (disablesleep + display sleep on lid close) viable, and what does it cost?

### Takeaway
It is the only proven-safe option for this machine today, and it is what the project already ships. The system stays fully in S0 with the display off.

No measured drain exists for this exact machine. The closest proxies are Deep Idle with the display engine still powered: about 3.5–4 W on an RPL-H laptop and about 7 W on an ADL-P laptop. That roughly brackets "screen off, awake-idle" too, so expect several %/hour rather than <1 %/h. The main risks are heat in a bag and the panel possibly staying lit if lid close doesn't trigger display sleep.

### Cited Findings
- `sudo pmset -a disablesleep 1` disables system sleep on battery and AC, including on lid close. Check it with `pmset -g | grep SleepDisabled`. Undo with `pmset -a disablesleep 0`; forgetting to undo it leaves the Mac unable to sleep. — [gadgethacks guide](https://apple.gadgethacks.com/how-to/how-to-keep-macbook-awake-with-lid-closed-3-scenarios-explained/); [Product Hunt / Clamshell article](https://www.producthunt.com/p/clamshell/the-annoying-difference-between-idle-sleep-and-lid-close-sleep-on-macos)
- A third-party guide claims raw pmset can leave the internal display lit under the closed lid, "silently burning battery for hours." This is a non-primary source and the claim is unquantified. — [gadgethacks guide](https://apple.gadgethacks.com/how-to/how-to-keep-macbook-awake-with-lid-closed-3-scenarios-explained/)
- `caffeinate` prevents idle sleep but not lid-close sleep. Tools such as Amphetamine, Sleepless and Clamshell wrap the same mechanism. Clamshell changes lid behavior and restores it when the lid opens. — [Product Hunt / Clamshell article](https://www.producthunt.com/p/clamshell/the-annoying-difference-between-idle-sleep-and-lid-close-sleep-on-macos)
- Power-draw proxies with the display engine powered and the package floor at PC2/PC3:
  - ADL-P Deep Idle with the display pipe powered: about 7 W. — [issue #1](https://github.com/labrouss/S0ixStandby/issues/1)
  - RPL-H Deep Idle with display at PC3: about 3.5–4 W whole system. — [issue #7](https://github.com/labrouss/S0ixStandby/issues/7)
  - Kaby Lake R, package in PC3 for the whole sleep: about 4.4 %/h. — [PLATFORMS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/PLATFORMS.md)
- Current local configuration (`HP-NOTES.md`): `install-tune.sh` sets these:
  - `pmset -a sleep 0 hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0` and `disablesleep 1`.
  - Display sleep 5 min on battery, 10 min on AC.
  - Removes `/var/vm/sleepimage`.
  — local file `/Users/bangmaple/hackintosh/HP-NOTES.md`

### Inferences
- Rough drain estimate: %/h ≈ watts ÷ battery Wh × 100. At 3–5 W awake-idle with the display off, a ~50–60 Wh pack (the ProBook's actual capacity is not verified here) loses roughly 5–10 %/h, or about 10–20 h from full. This is an estimate, not a measurement. Measure it on this machine with `pmset -g batt` over 1 h with the lid closed, or with `ioreg -rn AppleSmartBattery` InstantAmperage × Voltage.
- Ways to cut the awake-idle drain (speculative but low risk):
  - Lower the CPU power ceiling and turn off Turbo on lid close, for example with a LaunchDaemon watching `AppleClamshellState` via `ioreg -r -k AppleClamshellState`.
  - Turn off Wi-Fi/Bluetooth on lid close.
  - Set `pmset -b lowpowermode 1`.
  - Force display off with `pmset displaysleepnow` from the same daemon. That covers the "panel stays lit" risk if XeGfx doesn't honor the clamshell display-sleep request.
  I found no published hackintosh kext or tool built specifically for "lid close → blank display + throttle". It would be a small custom script built on these knobs.
- The lid event must reach macOS (`AppleClamshellState` toggles) for any lid-triggered action. That depends on the HP `LID0` ACPI device and the EC, which this research did not verify.

### Gaps
- I found no measured screen-off awake-idle power for Arrow Lake-H under macOS, or for this ProBook.
- I did not verify whether XeGfx's display actually powers down (backlight PWM 0 and panel power off) on display sleep or clamshell.

## Q3. Can Deep Idle / S0ix be reached with the GPU left powered (no GPU D3), and is it safe when the GPU driver ignores setPowerState?

### Takeaway
Technically, the S0ixStandby mechanics allow it. `-s0ixd3` skips devices that have a third-party driver, and the GPU reset at wake is off by default on non-TGL CPUs (`-s0ixnogpureset` also suppresses it).

But every documented case of Deep Idle with the display engine left powered gives a high package floor (PC2/PC3) and watts of draw, so the battery gain over display-off fake sleep is small. Wake behavior with a driver that ignores power transitions is unproven. Analogous reports include a framebuffer panic during sleep, black-but-backlit panels needing a modeset replay, and IOAccelerator deadlocks on wake. It is speculative and risky for XeGfx.

### Cited Findings
- S0ixStandby GPU-related boot-args — [BOOT-ARGS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/BOOT-ARGS.md):
  - `-s0ixnogpureset`: stops the iGPU reset at wake.
  - `-s0ixgpureset`: resets the iGPU at wake on non-TGL Gen11/12; off by default and untested.
  - `-s0ixrefclk`: applies i915's PCH display refclk workaround "with the display core down".
  - `-s0ixgpuprobe`: debug only.
- `-s0ixd3` puts only PCI devices with no macOS driver into D3hot, and "Devices with a third-party driver are skipped." So an iGPU owned by XeGfx would not be forced into D3 by S0ixStandby. — [BOOT-ARGS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/BOOT-ARGS.md)
- PLATFORMS.md: "the iGPU reset stays off unless -s0ixgpureset (untested there, e.g. with NootedGreen)" for Ice, Alder and Raptor Lake. — [PLATFORMS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/PLATFORMS.md)
- SETUP.md does not discuss what happens when a driver's `setPowerState` is ignored or fails. Nothing in it addresses non-WhateverXe or framebuffer-only setups. — [SETUP.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/SETUP.md)
- Evidence on wake with display powered or partly handled:
  - ADL-P/NootedGreen: Deep Idle works with DC9 blocked (display pipe powered), about 7 W, PC10 0 %, SLP_S0 0. — [issue #1](https://github.com/labrouss/S0ixStandby/issues/1)
  - RPL-H/NootedGreen: panel "backlit and black" after wake until the eDP modeset was replayed. — [issue #7](https://github.com/labrouss/S0ixStandby/issues/7)
  - TGL-H35: panel returns with backlight and no image (#3).
  - TGL MateBook 13: display dark after a power-button wake; a lid close/open cycle was needed (#24).
  - ADL-P ThinkBook 14+: WhateverXe acceleration deadlocks on wake (IOAcceleratorFamily2 spinlock) (#4).
  — [issue #3](https://github.com/labrouss/S0ixStandby/issues/3), [issue #24](https://github.com/labrouss/S0ixStandby/issues/24), [issue #4](https://github.com/labrouss/S0ixStandby/issues/4) (titles from GitHub search)
- Local note: polling-mode VoodooI2C cannot act as a wake source, and S0ixStandby lists no Arrow Lake platforms. — `/Users/bangmaple/hackintosh/HP-NOTES.md`

### Inferences
- A no-op `setPowerState` most likely acks immediately (IOPMAckImplied), so IOPMrootDomain will not stall on it. The sleep transition can proceed while the GPU stays in D0 with power wells and DMC as they were.
  - Best case: you get "Deep Idle with display engine on", which per the ADL/RPL analogues means PC2/PC3 and about 3–7 W. That is little better than fake sleep, plus the risk below.
  - Worse case: XeGfx's engines, GuC or display interrupts keep running during the CPU halt. This could cause hangs, lost interrupts, or a stale display that needs a modeset XeGfx never re-runs, because it got no power-on transition. That would leave a black screen requiring reboot.
- The resulting state is not "safe" in any documented sense. Treat it as a test-only experiment: external display unplugged, work saved, and `keepsyms=1 -v` to catch a panic, because the issue #1 "hang" was actually a panic hidden by the screen being off.
- The 26.7.3 kernel may carry the same Tahoe reserved-vtable `hwSaveNVRAM` issue, but that only affects Apple's TGL framebuffer path, not XeGfx. Not applicable unless the TGL framebuffer is also loaded.

### Gaps
- I found no report of S0ixStandby with XeGfx/WTLIntelGfx or with any non-TGL-framebuffer GPU driver.
- I did not verify what XeGfx 0.0.44 does with interrupts and GuC across a CPU halt.

## Q4. Could the system sleep from a GOP-only boot (UEFIGraphicsFB, no XeGfx)? Does S0ixStandby work with a firmware framebuffer?

### Takeaway
There is no documented case either way. S0ixStandby's docs never mention framebuffer-only setups. Historically, framebuffer-only or unaccelerated hackintoshes often come back from sleep with a blank screen, because nothing re-initializes the display after the firmware framebuffer is lost.

With the GOP framebuffer, nothing would power down the display engine either, so the PC floor would likely be just as high. Speculative, with low expected value.

### Cited Findings
- S0ixStandby SETUP/PLATFORMS/README do not address framebuffer-only or UEFI GOP setups. — [SETUP.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/SETUP.md); [PLATFORMS.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/PLATFORMS.md)
- Older InsanelyMac threads report blank screens on wake regardless of display card on Intel hackintoshes. These are old and not specific to UEFIGraphicsFB. — [InsanelyMac 44283](https://www.insanelymac.com/forum/topic/44283-no-wake-from-sleep-discussion-fixes-thread/); [WhateverGreen Intel FAQ](https://github.com/acidanthera/WhateverGreen/blob/master/Manual/FAQ.IntelHD.en.md)
- The S0ixStandby README says the LPS0 `_DSM` "display off/on" notifications are sent around the halt. These tell the firmware/PMC the display state; they do not drive the GPU. — [README](https://github.com/labrouss/S0ixStandby)

### Inferences
- In a GOP boot, if the iGPU hardware state survives S0ix (it is S0, so the device need not lose power), the GOP framebuffer could in principle still be scanning out after wake. If the panel or display power wells get gated, nothing in macOS can re-light it.
- Even if it worked, it would only help a GOP-only daily setup (no Metal), which the user doesn't run. Low value; only an academic test.

### Gaps
- I found no source testing S0ixStandby or any macOS Deep Idle with UEFIGraphicsFB/GOP-only framebuffers.

## Q5. Hibernation (hibernatemode 25) with GPU re-initialization on resume: viable? HP boot.efi RTC / BIOS 005 issue?

### Takeaway
Hibernation is the conceptually ideal workaround for a driver without suspend, because resume is a cold boot in which XeGfx re-initializes from scratch.

But no XeGfx or WhateverXe hibernation success is documented, and the S0ixStandby author's own HP attempt (HIBERNATION-FALLBACK.md) has two unresolved blockers:
1. boot.efi writes the hibernate key into RTC 0x80–0xAB, overlapping HP CMOS settings, which causes a CMOS reset (BIOS 005).
2. Restore hangs on the preview image.

Also, a kext doesn't really "cold init" on hibernate resume. The kernel restores the old memory image, so XeGfx would still need a working `setPowerState`/wake path to reprogram the hardware. That makes it unproven and likely broken for XeGfx.

### Cited Findings
- HIBERNATION-FALLBACK.md is a fallback plan; hibernation "is not working yet." — [HIBERNATION-FALLBACK.md](https://raw.githubusercontent.com/labrouss/S0ixStandby/main/docs/HIBERNATION-FALLBACK.md)
  - Settings: OpenCore `HibernateMode` Auto, then NVRAM; `pmset -a hibernatemode 25`; HibernationFixup 1.5.4; RTCMemoryFixup `rtcfx_exclude=80-AB`; `DisableRtcChecksum`. Planned: `AppleRtcRam=true` + NVRAM `rtc-blacklist` 80–AB, and `-hbfx-disable-patch-pci` for the restore hang. FileVault off.
  - The HP BIOS 005 cause: boot.efi writes the hibernation key into RTC 0x80–0xAB before macOS runs, overlapping HP's CMOS settings. "This part is NOT fixed yet." Every failed restore reset the CMOS.
  - Results: CMOS resets on restore, and restore hangs on the distorted preview image. No successful restore.
  - Expected timing (not measured): about 10–30 s to write about 16 GB to NVMe; resume ≈ normal boot time.
- HibernationFixup — [HibernationFixup README](https://github.com/acidanthera/HibernationFixup):
  - It copies `IOHibernateRTCVariables` (the encryption key) to NVRAM so boot.efi can read it when RTC is limited.
  - It patches IOPCIFamily to avoid the hang and black screen after resume, which skips `restoreMachineState`. `hbfx-patch-pci=XHC,IMEI,IGPU` limits that to listed devices.
  - `hbfx-ahbm` flags: 1 = hibernate instead of sleep, 2 = when the lid is closed, 4 = on AC disconnect, and so on.
- Local notes record an earlier 005 RTC Power Loss on this ProBook, fixed via DSDT RTC `_CRS` IO length 8→2 plus `DisableRtcChecksum`. They also say hibernatemode 25 "isn't a working route on these machines." — `/Users/bangmaple/hackintosh/HP-NOTES.md`

### Inferences
- **Blocker 1 (HP CMOS)**: the obvious mitigation is to keep the key out of RTC entirely. That means OpenCore `HibernateMode=NVRAM` + HibernationFixup + `rtc-blacklist`/RTCMemoryFixup for 0x80–0xAB. The S0ixStandby author lists this as planned but untested; it is the next step to try only if hibernation is pursued.
- **Blocker 2 (GPU)**: on hibernate resume, the restored kernel calls `setPowerState(on)` on drivers. With XeGfx's no-op, the GPU would hold whatever state boot.efi/GOP left, not XeGfx's programmed state. That most likely gives the same black-screen or hang as the preview-image hang. A working hibernation therefore also needs XeGfx suspend/resume support. This is speculative but follows from how hibernation restore works.
- **Crude variant (speculative)**: "hibernate = shutdown + session restore", with GPU kexts re-probed. macOS has no supported mechanism for this.

### Gaps
- I found no XeGfx, WTLIntelGfx, WhateverXe or NootedGreen hibernation success report.
- I found no measured hibernate write or resume times on these setups.

## Overall evaluation for the HP ProBook 4 G1i (summary inferences)
- **Proven on similar hardware**: only S0ixStandby + WhateverXe on TGL/ADL/RPL (0.07–0.25 W sleeps) and S0ixStandby + NootedGreen on ADL/RPL (1.7–7 W). Both depend on Apple's TGL framebuffer sleep path, which XeGfx doesn't use.
- **Viable now**: display-off fake sleep. Lid close is handled by `disablesleep 1` + display sleep; optionally add a lid-watch daemon that forces `displaysleepnow`, turns off radios and lowers the power ceiling. Expect several %/hour; measure it.
- **Speculative, test only**: S0ixStandby Deep Idle with XeGfx left in D0 (`-s0ixnogpureset`, no `-s0ixgpureset`, `-s0ixd3` naturally skips the iGPU). Expected small power benefit (PC2/PC3 floor) and high wake risk.
- **Speculative, low value**: S0ixStandby with UEFIGraphicsFB only. No reports, no Metal.
- **Blocked**: hibernatemode 25. The HP CMOS 005 reset and the restore hang are unresolved even for the S0ixStandby author's HP, and XeGfx would still need resume support.
- **Real fix**: suspend/resume in XeGfx itself, i.e. power-well/DC-state release plus a modeset on resume, as the reported private Fromnowon `xg_i915_pm.c` does. This is unverified publicly.
