# Origin and obtainability of the XeGfx PM (suspend/resume) layer in Fromnowon/ThinkBook-14-G7-IAH-Hackintosh

Research date: 2026-12-14. Method: full git clones (GitHub's unauthenticated API was rate-limited) of Fromnowon/ThinkBook-14-G7-IAH-Hackintosh (HEAD 2d95c35, 2026-12-10), Mountainatic/ArrowWhatever (HEAD 555fbb2f, 2026-11-06, only branch `main`), watchthelight-labs/NvGfx (also published as WTLNvidiaGfx, all branches and tags), watchthelight-labs/WTLIntelGfx (= watchthelight-labs/XeGfx, all branches and tags v0.0.22–v0.0.48), samwu07/xegfx-thinkbook14plus-mtl, hepengfei00/XeMac, and every public fork of WTLIntelGfx and NvGfx listed on GitHub. I searched with `git log --all -S` and path searches. I also inspected the locally installed Honor XeGfx 0.0.44 binary (/Library/Extensions/XeGfx.kext) with `strings` and `nm`. The local inspections have no URL and are marked "local".

## Q1. Which upstream repo, branch, commit or tag contains xg_i915_pm.c, xg_sleep_exec_enter and gSleepGateClosed?

### Takeaway
No public repository contains them. Fromnowon's patches only modify these files and symbols; they already existed in Fromnowon's private working tree before the first public commit. That tree is a "locally modified XeGfx 0.0.44" (NvGfx `xe` branch, commit 5a19a73f) with the ArrowWhatever patches applied. Public XeGfx/WTLIntelGfx 0.0.22–0.0.48, NvGfx, ArrowWhatever, all public forks and Honor's binary have no system suspend/resume layer.

### Cited Findings
- Fromnowon's lock file names its graphics base as ArrowWhatever commit `555fbb2f3c29a1a1b2c5a298ee2107222d28baf4`, "Reference base for uncompressed eDP 120 Hz modeset & XeGfxDisplay B1 NVRAM persistence". Patches 0001–0037 are registered under that base, all with status "production". — [upstream.lock.json](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/upstream.lock.json)
- The patches README lists the graphics base as "`XeGfx` / `ArrowWhatever` (`555fbb2f`) / `XeMTLDriver`". It gives no separate public source for the XeGfx core. — [patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)
- ArrowWhatever is a patch set, not a source tree. Its NOTICE says: "仓库不包含上游驱动的完整源代码" (it does not contain the upstream driver's full source code). Its upstream is watchthelight-labs/NvGfx, branch `xe`, base commit `5a19a73f36249efb99c44c3f9cb34603ef0c0eb8` (XeGfx 0.0.44), under the PolyForm Noncommercial 1.0.0 license. The XeMTL plugin comes from `497d521e…` (0.0.35). — [ArrowWhatever NOTICE.md](https://github.com/Mountainatic/ArrowWhatever/blob/main/NOTICE.md); [docs/building.md](https://github.com/Mountainatic/ArrowWhatever/blob/main/docs/building.md)
- The upstream commit is dated 2026-10-24: "xegfx 0.0.44: xegfx.irqoff_check=0 turns the interrupts-off checker off…" — [NvGfx commit 5a19a73](https://github.com/watchthelight-labs/NvGfx/commit/5a19a73f36249efb99c44c3f9cb34603ef0c0eb8)
- Local git analysis of that commit:
  - It has no `xg_i915_pm.c` and no `shim/src/i915/` directory. Its i915 glue files are only `gpu/xkpi/src/i915/xg_i915_exec.c` and `xg_i915_map.c`.
  - `gpu/xegfx/shim/src/xnu/xg_kext.cpp` is 950 lines, with no match for `gSleepGate`, `xg_sleep_exec`, `setPowerState`, `WillSleep` or `kIOMessageSystemWillSleep`.
  - `xg_fd.cpp` has no sleep gate.
  - No commit on any NvGfx branch ever touched a path matching `*xg_i915_pm.c`. That covers `xe`, `intel-xe`, `xe-2.6.2`, the `nvgfx-*` branches and `main`. — (local clone of [NvGfx](https://github.com/watchthelight-labs/NvGfx))
- WTLIntelGfx (the XeGfx repo) has the same gaps on all branches and tags:
  - Branches checked: `main` (137618a, 2026-11-30), `xe-next` (3800430, 2026-11-12), `cursor-guard-fw-base`, `xe-barrier-snapshot`, `intel-brightness` and `xe-zerocopy-flip`. Tags checked: v0.0.45–v0.0.48 and `xeintelfb-0.10`.
  - None has a `shim/src/i915/` directory or an `xg_i915_pm.c` file.
  - `git log --all -S gSleepGateClosed` and `-S xg_sleep_exec_enter` return nothing.
  - `xg_kext.cpp` is 1026–1064 lines, and its only sleep-related call is an `IOSleep(100)`. — (local clone of [WTLIntelGfx](https://github.com/watchthelight-labs/WTLIntelGfx))
- ArrowWhatever's 37 patches (about 56.8k lines) contain no `xg_i915_pm`, `gSleepGate` or `xg_sleep_exec`. Its patches to `xg_kext.cpp` are display, GGTT, AUX and CCS work: 0008, 0011, 0020, 0022, 0023, 0028 and 0035. — (local clone of [ArrowWhatever](https://github.com/Mountainatic/ArrowWhatever))
- No public fork contains a path matching `*xg_i915_pm.c` or a commit adding `gSleepGateClosed`:
  - WTLIntelGfx forks: CodeBH0/WTLIntelGfx-185h-hybrid (last commit 2026-12-07), InSnh-Gd, KSLengYu (2026-12-12), RuyimgByCN (2026-12-05), samwu07, thebcd69 and zdienos.
  - NvGfx forks: jwx29/NvGfx. — (local clones; fork list from [WTLIntelGfx forks](https://github.com/watchthelight-labs/WTLIntelGfx/forks) and [NvGfx forks](https://github.com/watchthelight-labs/NvGfx/forks))
- A web search for the exact strings `xg_i915_pm`, `gSleepGateClosed` and `xg_sleep_exec_enter` returned no page containing them. — (WebSearch, 2026-12-14)
- The PM file and gate predate Fromnowon's sleep patches. The file and gate appear only as context lines and modified lines in Fromnowon's patches, never as newly added files:
  - Patch 0005 (`--- a/shim/src/i915/xg_i915_pm.c`) adds a call around line 174 of an existing file.
  - Patch 0008 rewrites an existing `extern "C" int xg_sleep_exec_enter(unsigned long cmd)` and an existing `gSleepGateLock`/`gSleepGateClosed`/`gSleepActiveExec` gate in `xg_kext.cpp`. It also replaces an existing `sleep_gate = (nr == 0x69 || nr == 0x54)` check in `xg_fd.cpp`.
  - The diff timestamps in 0009 show `xg_i915_pm.c` already present on 2026-12-01 13:26:09. — [0005](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0005-xegfx-pm-cursor-reapply.patch), [0008](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0008-xegfx-darkwake-d3-ioctl-gate.patch), [0009](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0009-xegfx-irqoff-bootarg-and-pm-diag.patch)
- In the first public commit (2026-12-01), the README already said "S0ix 睡眠 | 已测得 S0ix 驻留和 GPU 恢复。物理电源键唤醒在重复测试中仍会失败。" (S0ix residency and GPU recovery measured; physical power-button wake still fails in repeated tests). The repo history contains no commit that introduces the PM layer. — (local `git show e6c7107:README.md`; [commit history](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/commits/main))
- In WTLIntelGfx issue #30 (opened 2026-12-01), Fromnowon describes the build as "a locally modified XeGfx 0.0.44 stack" with "persistent `mode=3` S0ix display/i915 suspend-resume (`Package C10 ~99%`, `SLP_S0 ~91–93%`, power-button and lid wake)". The issue has no maintainer reply. — [WTLIntelGfx #30](https://github.com/watchthelight-labs/WTLIntelGfx/issues/30)
- Context lines in the patches show what the hidden file does:
  - It finds the i915 `pci_dev` (`xg_pm_find_pdev`).
  - It calls `xg_dma_acpi_set_target_state(0)`, records `pci_get_powerstate`, and runs the Linux i915 `dev_pm_ops` callbacks (`pm->prepare`, … through complete). It times each step in a trace struct (`tr->dstate_pre`, `tr->res_rc`, `tr->comp_us`, `tr->post_wedged` per GT).
  - It checks `intel_gt_is_wedged` after resume.
  - In other words, it drives Linux i915's own system-suspend path from macOS power events. — [0018 patch](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0018-xegfx-dyn-psr1-and-arl-dc5-diag.patch), [0005](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0005-xegfx-pm-cursor-reapply.patch)
- Honor's binary (local check):
  - Installed Honor XeGfx 0.0.44 SHA-256: `a4818b75f97618f11e66eb9bfcadb6d9fef03cb5cd347aa059303fa67e09b57f`.
  - Its embedded build paths are `/Users/change48/src/aw/dl/clean/WTLNvidiaGfx-5a19a73f36249efb99c44c3f9cb34603ef0c0eb8/gpu/xkpi/src/i915/xg_i915_{exec,flip,map}.c`. So the same NvGfx 0.0.44 base plus ArrowWhatever-style patches, but no `xg_i915_pm.c`.
  - It has no symbols for `xg_sleep*`, `xg_pm*`, `pm_diag` or `cursor_reapply`. The `xg_*` symbols with power-related names are only `xg_pci_*_powerstate_method`, `xg_vgapci_get_powerstate`, `xg_cv_sleep` and the wakeup helpers.
  - Stock Linux i915/drm suspend functions are compiled in, for example `drm_atomic_helper_suspend` and `__intel_display_driver_resume`, but nothing calls them on macOS sleep.
- Other projects confirm upstream has no suspend/resume:
  - samwu07 (ThinkBook 14+ MTL, XeGfx-based): "XeGfx also has no suspend and resume: the GPU would come back without its GuC, GGTT and display state. Hibernation (S4 exists) fails the same way." — [samwu07 README](https://github.com/samwu07/xegfx-thinkbook14plus-mtl/blob/main/README.md)
  - XeMac (hepengfei00) lists sleep/wake as "未验证" (untested), KNOWN-ISSUES POWER-01. — [XeMac README.zh-CN](https://github.com/hepengfei00/XeMac/blob/main/README.zh-CN.md)

### Inferences
- The PM layer is very likely Fromnowon's own unpublished code, written in its private tree between ArrowWhatever's last commit (2026-11-06) and Fromnowon's first public commit (2026-12-01). The tree layout supports this: Fromnowon's tree has a new `shim/src/i915/` directory, while upstream keeps i915 glue in `gpu/xkpi/src/i915/`. It may have been adapted from an unpublished experiment by another author, but no evidence of that was found.
- The base is almost certainly NvGfx 0.0.44 (5a19a73) plus ArrowWhatever 0001–0037 plus Fromnowon's private changes, not WTLIntelGfx 0.0.48. Two clues point this way. Patch 0009 edits the `xegfx.irqoff_check` `xg_env_has` line that NvGfx added in 0.0.44. Fromnowon's patch paths also mix `gpu/xkpi/...` with `shim/...`, which matches the NvGfx monorepo layout.

### Gaps
- I could not search GitHub code search with authentication (no `gh`, API rate-limited), so a private or unindexed copy cannot be ruled out. Public forks were checked exhaustively as of 2026-12-14.
- Chinese forums (pcbeta, bilibili, zhihu) were not searched within the tool budget. No evidence was found that Fromnowon posts the source there.

## Q2. Does Fromnowon publish prebuilt kexts or EFI zips that include the PM layer?

### Takeaway
No. The repo has no releases and no tags. The README says it provides no prebuilt EFI. The XeGfx, XeGfxAccel and XeGfxDisplay binaries are not in the repo, and the full XeGfx source with `xg_i915_pm.c` is not published. Only diffs against it are.

### Cited Findings
- The releases page says "There aren't any releases here", and the tags page lists none. — [Releases](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/releases), [Tags](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/tags)
- README: "仓库只提供可审计的 ACPI、OpenCore 配置、Kext 源码与补丁栈，不提供免编译 EFI 包。" (only ACPI, OpenCore config, kext sources and patch stacks; no ready-to-use EFI). — [README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/README.md)
- The repo tree has kext source only for ThinkBookECWake, ThinkBookHWPFix and ArlDmic, plus Info.plist-only stubs (CPUFriendDataProvider, UTBMap, ThinkBookI2CArrowLakeH). It contains no XeGfx*.kext binaries. CI builds only ThinkBookECWake, ArlDmic and ThinkBookHWPFix. — [ci.yml](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/.github/workflows/ci.yml); local tree listing
- Licensing: the repo carries PolyForm Noncommercial 1.0.0 and ArrowWhatever's NOTICE for the graphics lineage. — [licenses/](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/tree/main/licenses)

### Inferences
- The patches cannot be applied to any public tree, because the target files and functions are absent from every public base. Rebuilding Fromnowon's XeGfx would mean rewriting `xg_i915_pm.c`, the macOS power hook that calls it, the gate in `xg_kext.cpp` and the `xg_fd.cpp` sleep gate from scratch. The context lines of 0005, 0008, 0009 and 0018 give a partial skeleton. The other option is asking Fromnowon for the source; the WTLIntelGfx #30 offer "Happy to split or reshape any part of it for upstream" suggests they may be willing.

### Gaps
- No URLs, versions or SHAs exist for Fromnowon binaries because none are published.

## Q3. What exactly do Fromnowon's sleep-related patches change, and which base do they target?

### Takeaway
They are fixes layered on top of an existing, working PM layer. They re-apply the cursor after resume, block duplicate WillSleep calls during DarkWake, block DRM ioctls while the GPU is in D3, add PM diagnostics and a boot argument that removes a 20 ms wakeup timer, and handle PSR/DC5 across suspend. They target XeGfx 0.0.44 + ArrowWhatever (555fbb2f) + Fromnowon's private changes, plus ArrowWhatever's XeGfxAccel (`accel/nvrm-accel.cpp`, NMX/NVAccel lineage).

### Cited Findings
- **0005 xegfx-pm-cursor-reapply** (21 lines): in `shim/src/i915/xg_i915_pm.c`, after a successful resume (`tr->res_rc == 0`) it calls `xg_kms_cursor_reapply()`. Issue #30 explains that this "restores `CUR_BASE` from the stolen GGTT after S0ix resume". — [0005](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0005-xegfx-pm-cursor-reapply.patch); [#30](https://github.com/watchthelight-labs/WTLIntelGfx/issues/30)
- **0007 xegfxaccel-dm-dup-willsleep-guard** (104 lines):
  - In XeGfxAccel, it changes `IOAccelDisplayMachine::display_mode_will_change` from `void` to `bool` in `accel/iofam/*.h`.
  - In `accel/nvrm-accel.cpp` (`NVDisplayMachine`), it skips a duplicate `WillSleep` when the accelerator flag at offset `0xc78` bit 0 says the device is already asleep and the mode-change count `mc > 0`.
  - It adds the sysctls `debug.xegfxaccel_dm_dup_sleep_skip` and `debug.xegfxaccel_dm_state`.
  - Purpose per the patches README: block the duplicate `WillSleep` during DarkWake → Maintenance Sleep, which caused an `fModeChangeCount` mismatch and a black screen. — [0007](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0007-xegfxaccel-dm-dup-willsleep-guard.patch); [patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)
- **0008 xegfx-darkwake-d3-ioctl-gate** (203 lines):
  - `xg_fd.cpp`: DRM `open` and `close` now go through `xg_sleep_exec_enter(0x00ff0001/2)`. The old gate covered only ioctl nr 0x69/0x54. Now every DRM ioctl is gated: wait ioctls (nr 0xc3, 0xca, 0x6c) go through a new `xg_sleep_wait_gate` that does not count active executions, and all others go through `xg_sleep_exec_enter`.
  - `xg_kext.cpp`: the existing `xg_sleep_exec_enter` is split into `xg_sleep_gate_enter_impl(cmd, track_active)`, and the log threshold changes from `blk <= 8` to `<= 16`.
  - While `gSleepGateClosed` is set, a user client returns `kIOReturnNotReady`, the stage sysctl reports "suspended", the GT act-MHz sysctl returns 0, and the `xgGtMin` write returns EBUSY.
  - Purpose: remove the `MMIO unreliable` and GuC-reset timeouts that occurred during DarkWake in PCI D3. — [0008](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0008-xegfx-darkwake-d3-ioctl-gate.patch); commit fecc051 "修复长睡 DarkWake 复睡黑屏、电源键窗口与 D3 MMIO 报错" (fixes the black screen on re-sleep after a long DarkWake, the power-button window, and D3 MMIO errors), 2026-12-01 ([history](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/commits/main))
- **0009 xegfx-irqoff-bootarg-and-pm-diag** (218 lines):
  - Adds a `PE_parse_boot_argn("xegfx.irqoff_check")` boot-arg path to the 0.0.44 irqoff checker. Setting it to 0 removes the 20 ms debug wakeup timer.
  - Adds `xg_i915_pm_diag_text()` to `xg_i915_pm.c` (reads GT0 RC6, media MC6, DC_STATE_EN, DMC DC5/DC6 counters, PSR param) and exposes it as `debug.xegfx_pm_diag`, wrapped in `xg_sleep_exec_enter(0x504D0001)`.
  - Adds `debug.xegfx_pcie_diag` (MSRs E2/774/772 plus an IOPCIDevice walk). — [0009](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0009-xegfx-irqoff-bootarg-and-pm-diag.patch)
- **0018 xegfx-dyn-psr1-and-arl-dc5-diag** (192 lines):
  - Adds the `xegfx.dyn_psr=1` boot arg and the sysctl `debug.xegfx_dyn_psr`: PSR1 plus on-demand vblank and DMC DC5 after more than 400 ms idle, with a 45 s boot guard.
  - In `xg_i915_pm.c`, calls `xg_dyn_psr_suspend_prep()` before `pm->prepare` and `xg_dyn_psr_resume_post()` before the cursor re-apply.
  - For `DISPLAY_VER >= 14` (Arrow Lake), reads `DG1_DMC_DEBUG_DC5_COUNT (0x134154)` / `DG1_DMC_DEBUG3`.
  - Paired with 0019 (xkpi on-demand vblank).
  - Reported results: idle power drops from 12.533 W to 9.874–10.075 W, "S0ix `mode=3` 回归无损" (no regression in S0ix mode=3). — [0018](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/graphics/0018-xegfx-dyn-psr1-and-arl-dc5-diag.patch); [patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)
- Other sleep-adjacent pieces outside XeGfx:
  - ThinkBookECWake v1.2.2 + `SSDT-ECWAKE-ThinkBook` (drains EC `_Q47` before sleep, waits 25 ms after wake for the EC).
  - I219-V S0ix patch, VoodooI2C LPSS D3 PM patch, Goodix wake patch.
  - S0ixStandby is pinned to `labrouss/S0ixStandby v0.5.15`.
  - Results: a 68.08 h lid-closed sleep on battery with `SLP_S0` 99.6%, about 0.59%/h, about 65 DarkWakes all re-slept, 2.516 s lid wake, and no GPU reset or MMIO errors. — [docs/status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md); [upstream.lock.json](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/upstream.lock.json)
- The patch headers carry local timestamps of 2026-12-01 and 2026-12-02. That dates when the private base files were last changed. — (patch headers in 0009 and 0018)

### Inferences
- Several pieces this setup depends on are not in any public patch: the macOS power hook (likely `setPowerState` or a `registerPrioritySleepWakeInterest` handler in the private `xg_kext.cpp`), the gate open/close logic that sets `gSleepGateClosed`, and the call into the `xg_i915_pm.c` suspend/resume functions. The patches show they exist, not how they work.
- Note the S0ixStandby version difference: Fromnowon pins v0.5.15, while the local HP notes say 0.10.2 is the latest. That needs checking separately.

### Gaps
- The full `xg_i915_pm.c` (about 185 lines before the patches, judging by hunk offsets) and the gate logic in `xg_kext.cpp` are not visible.

## Q4. Could these binaries or patches replace Honor's 0.0.44 stack on another 7D51 laptop?

### Takeaway
Not directly. There are no binaries to swap in, and the patches cannot be built without Fromnowon's private base. The architecture is closer to Honor's than to upstream 0.0.48, though. Both are NvGfx 0.0.44 5a19a73 plus ArrowWhatever-lineage display kexts (XeGfxDisplay, XeGfxIntelFB, XeGfxAGDC, NMX XeGfxAccel). That makes a port of the PM layer into Honor's lineage plausible if the source is obtained or rewritten. Panel timing and NVRAM gating would need to be redone for the HP 1920x1200@60 panel.

### Cited Findings
- Honor's core and Fromnowon's base come from the same NvGfx commit. Honor's binary build path contains `WTLNvidiaGfx-5a19a73f36249efb99c44c3f9cb34603ef0c0eb8` under `/Users/change48/src/aw/...` ("aw" probably means ArrowWhatever). ArrowWhatever's base is the same `5a19a73f` (0.0.44). — local strings on /Library/Extensions/XeGfx.kext; [ArrowWhatever NOTICE](https://github.com/Mountainatic/ArrowWhatever/blob/main/NOTICE.md)
- Honor's porting plan:
  - "上游 0.0.48 官方 release 无任何显示代码（`xg_display*` 符号为 0），换上即无屏" (the official 0.0.48 release has no display code; swapping it in gives no screen).
  - Honor's 0.0.44 exports 27 `xg_display*` and 16 `XeGfxDisplayNub` symbols; 0.0.48 has 0 of each.
  - "本机 XeGfxDisplay 0.5 上游没有，是自建件" (XeGfxDisplay 0.5 does not exist upstream; it is a self-built component).
  - Accel 0.9 is incompatible with the current M3d architecture.
  - Source: change-48/HONOR-MagicBook-Art-14-2025-Hackintosh `PORTING-PLAN-Arc140T.md` §16.3. Local copy: /Users/bangmaple/hackintosh/repo_src/PORTING-PLAN-Arc140T.md, lines 15, 356, 381.
- Honor's display gating requires three binary NVRAM gates in 7C436110: `xegfx-disp-phase=%02`, `trial=%01`, `expose=%01`, and clearing `xegfx-disp-starts`/`xeintelfb-starts`. Honor lists sleep as a non-goal ("非目标…sleep"; "sleep 不可触发", meaning sleep cannot be triggered). — same local PORTING-PLAN, lines 49, 90, 120
- Fromnowon's display stack is ArrowWhatever's: the XeGfxDisplay adapter (AW 0015/0018/0021/0025), XeGfxIntelFB panel and detailed timings (AW 0003/0010/0014), AGDC (0004/0013/0017/0030) and XeGfxAccel (0002/0009/0012/0024/0029). Fromnowon adds 0001 (1 kHz pixel-clock tolerance for 3072×1920@120 eDP), 0002/0034 (XeGfxDisplay B1 brightness persistence) and 0007 (in `accel/nvrm-accel.cpp`). — [ArrowWhatever building.md](https://github.com/Mountainatic/ArrowWhatever/blob/main/docs/building.md); [Fromnowon patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)
- Fromnowon's machine shares the GPU with the target: 285H, `8086:7D51`, Tianma 3072×1920 eDP at 120 Hz over HBR3 x4 uncompressed, macOS 26.0 (25A354). — [#30](https://github.com/watchthelight-labs/WTLIntelGfx/issues/30); [upstream.lock.json](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/upstream.lock.json)
- Another 7D51 machine (journeyaway, 285H mini PC) fails at stage 4 with -71 on public 0.0.48 under macOS 26.7.4. Public 0.0.48 is therefore not a safe drop-in either. — [WTLIntelGfx README tester table](https://github.com/watchthelight-labs/WTLIntelGfx/blob/main/README.md)

### Inferences
- What would need redoing on the HP machine (1920x1200@60, macOS 26.7.3 25G342):
  1. Obtain or rewrite `xg_i915_pm.c`, the macOS sleep/wake hook and the `gSleepGate*` logic. Then port them into the core source Honor actually built (NvGfx 5a19a73 + Honor's ArrowWhatever-derived patches; Honor's exact core patch set is not public as source).
  2. Apply equivalents of 0005, 0008, 0009 and 0018.
  3. Apply 0007 to the XeGfxAccel/NMXAccel source Honor used. This is risky because 0007 hard-codes object offsets (`0xc78`, `0x108`, `0x10c`) that are specific to that build.
  4. Re-check that XeGfxDisplay 0.5 survives a display power-off and re-modeset after i915 resume. Honor's XeGfxFramebuffer `setPowerState` is reportedly a no-op, so it may need a real implementation.
  5. Keep the HP panel-timing changes instead of Honor's hardcoded 3120x2080 fallback. Fromnowon's 0001 120 Hz clock patch is panel-specific and would not apply.
  6. Keep the NVRAM gates (`xegfx-disp-phase`/`trial`/`expose`), since the XeGfxArm match trigger depends on them. Fromnowon's tree may use ArrowWhatever's newer gate semantics, so the gates must be reconciled.
  7. Rebuild against macOS 26.7.3 KPIs. Fromnowon targets 26.0, and the Honor and ArrowWhatever builds target 26.7.x.
- Even with all of that, the rest of the platform must allow S0ix: S0ixStandby, ACPI (`SSDT-DEEPIDLE`, EC wake) and peripheral D3 (I2C/LPSS, Wi-Fi, NIC). Fromnowon needed separate fixes for each of these, and they are board-specific.
- Feasibility estimate: high effort. This means kernel C work on an i915-on-XNU shim without the reference source. Contacting Fromnowon (issue #30 or a repo issue) to ask for the base `xg_i915_pm.c`/`xg_kext.cpp` is the cheapest path. The PolyForm NC license permits sharing for noncommercial use.

### Gaps
- I did not verify the Honor repo's public statements directly on GitHub in this session. Its claims come from a local copy of its PORTING-PLAN.
- The claim that Honor's `setPowerState` is a no-op comes from local HP notes, not a primary URL.

## Q5. Issues and discussions about suspend/resume status, "mode=3", and known failures

### Takeaway
WTLIntelGfx #30 is the only upstream thread that reports working XeGfx S0ix (Fromnowon, mode=3). The maintainers have not replied, and nothing has been merged. Other XeGfx users report that sleep is off or untested because upstream has no suspend/resume.

### Cited Findings
- #30 (Fromnowon, 2026-12-01): "persistent `mode=3` S0ix display/i915 suspend-resume (`Package C10 ~99%`, `SLP_S0 ~91–93%`, power-button and lid wake)". The follow-up reports "A 60 s `mode=3` S0ix sleep/wake regression kept `C10: 99%` and `SLP_S0 91–93%`", with an unchanged WindowServer PID, `flip_fail=0` and no panics. The author has not checked whether an unmodified upstream release behaves the same way. There are no maintainer replies, labels or linked PRs. — [WTLIntelGfx #30](https://github.com/watchthelight-labs/WTLIntelGfx/issues/30)
- An issue search for sleep/suspend/S0ix in WTLIntelGfx returns #30, #24, #23, #15, #11, #10 and #4. None has sleep in its title, so the matches are incidental. — [issue search](https://github.com/watchthelight-labs/WTLIntelGfx/issues?q=is%3Aissue%20sleep%20OR%20suspend%20OR%20S0ix)
- Fromnowon's own known failures:
  - Before 0008, there were DarkWake re-sleep black screens, a power-button window problem and D3 `MMIO unreliable`/GuC-reset errors (fixed 2026-12-01).
  - The initial README said power-button wake failed in repeated tests.
  - After the 68 h test, `com.apple.dock.extra` crashed once and 13 PMC blocker domains remained. — [docs/status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md); [patches/README.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/patches/README.md)
- "mode=3" refers to the S0ix mode used with S0ixStandby and the `IOPMSystemSleepType=7` path. ArlDmic's verification notes "维持 `IOPMSystemSleepType=7`" (keeps `IOPMSystemSleepType=7`). — [docs/status.md](https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh/blob/main/docs/status.md)
- samwu07: sleep off; XeGfx loses GuC, GGTT and display state on resume; S4 fails the same way. — [samwu07 README](https://github.com/samwu07/xegfx-thinkbook14plus-mtl/blob/main/README.md)

### Inferences
- Upstream has accepted no suspend/resume work as of 2026-12-14 (WTLIntelGfx main at 2026-11-30, xe-next at 2026-11-12). Waiting for upstream is not a near-term path.

### Gaps
- pcbeta, bilibili and zhihu were not searched. Comments on #30 after 2026-12-01 beyond what the fetch showed are unknown.
