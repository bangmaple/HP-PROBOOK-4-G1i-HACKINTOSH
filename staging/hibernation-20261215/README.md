# Hibernation (safe sleep / standby to disk) on the HP ProBook 4 G1i: staged 2026-12-15

Status: **staged, not installed, never tested on hardware.** Nothing was written to OCBOOT, NVRAM or pmset.

Verdict: hibernation is **not impossible** on this machine. The audit's "not available" describes the current
configuration. The hard blockers are known and the staged change removes them. One open question has to be answered by
a hardware test: whether XeGfx comes back from a cold-POST restore. The firmware has a working `_S4`, so mode 25
doesn't depend on S0ix at all.

## 1. Why hibernation can't work today (proven)

| # | Blocker | Evidence |
|---|---|---|
| B1 | **The image key has nowhere to go.** The DSDT RTC `_CRS` is `IO(0x70, len 2)`, the HP 005 fix in `patch_dsdt.py`, so AppleRTC sees one 128-byte bank. It logs `RTC: Only single RAM bank (128 bytes)` every boot. Since 10.13.6 xnu only puts `IOHibernateRTCVariables` on IOPMrootDomain, and AppleRTC would normally write it to CMOS 0x80-0xAB. With one bank, boot.efi never gets the key, so the image would be thrown away and the laptop would cold boot. | `evidence/rtc-single-bank.txt`, `evidence/dsdt-sleep-rtc.txt`; xnu `IOHibernateIO.cpp` (the key is only `setProperty`'d on the root domain); OC `AppleHibernate.c` ("If RTC variables is still written to NVRAM… Prior to 10.13.6"); HibernationFixup README |
| B2 | **OpenCore ignores hibernation.** `Misc>Boot>HibernateMode=None`. | OC log: `Translated HibernateMode None to 0` / `Hibernation activation - Invalid Parameter` (`evidence/oc-log-hibernate-lines.txt`) |
| B3 | **No HibernationFixup**, so nothing copies the key to NVRAM. | Kernel>Add has no such kext |
| B4 | **HibernationFixup alone isn't enough.** Since 1.4.7 (commit `81eac62`, Dec 2022), 1.5.4 hooks `IOHibernateSystemSleep` (the hook that writes the key to NVRAM) **only** when `hbfx-ahbm` has bit 1, 16 or 32, or capacity bits. Before that commit it was hooked whenever the RTC had one bank. Without a boot-arg the kext loads and does nothing useful here. | `kern_hbfx.cpp` @1.5.4 lines 668-683; old version line 641 |
| B5 | pmset `hibernatemode 0`, `standby 0` (install-tune.sh / `sleep-mode.sh on`, by design). | `evidence/pmset-before.txt` |

Not blockers (checked):
- **Firmware S4 exists.** `SS4=One`, `_S4` = SLP_TYP 6, `_S5` = 7, `_S3` gated by `SS3=0`. Mode 25 = image + ACPI S4 (soft-off), independent of S0ix.
- **Native NVRAM persists kernel writes across reboots.** `AAPL,PanicInfo000K/L/M`, written by the kernel at a panic, are still present. `WriteFlash=true`, no emulation.
- **CMOS stays untouched on this path.** With `HibernateMode=NVRAM`, OC reads and erases `IOHibernateRTCVariables` in NVRAM and never calls `OcRtcWrite` (AppleHibernate.c; only the RTC/Auto modes write "DEAD" to RTC 0x80+). boot.efi has no Apple RTC RAM protocol here because `AppleRtcRam=false`; the OC log shows `EB.WL.PWLFRTC|NONE … Err(0xE)`. AppleRTC can't reach 0x80+ (single bank). On the EliteBook 840 G8, the 005 CMOS resets came from RTC writes to 0x80-0xAB with an 8-byte RTC range and Auto mode; that path is closed here. Staying conservative: write the BIOS settings down first.
- FileVault is off. NVMe SN5000S on IONVMeFamily (polled I/O). 32 GiB RAM, **37 GiB free** on Data. `Hibernate File Min` is 16 GiB, and the image can reach about RAM size, so that's tight: free up space if you can.
- Booter quirks are the standard modern set (`AvoidRuntimeDefrag`, `RebuildAppleMemoryMap`, `SetupVirtualMap`, `ProvideCustomSlide`, `SyncRuntimePermissions`). OC handles the hibernate memory map itself (`AppleMapPrepareForHibernateWake`). `DiscardHibernateMap` stays off and is only a fallback.
- **The Aux KC isn't involved in a restore.** boot.efi loads the image, not a kernel collection, so OC injects no kexts and nothing gets linked. The image holds the running kernel plus every loaded kext (Boot KC, Aux KC, `/Library/Extensions` XeGfx core).

## 2. What macOS does with sleep here (proven from this machine's logs)

Every sleep since Deep Idle was enabled: `PMRD: sleep params v2, type 7` (`kIOPMSleepTypeDeepIdle`), from X86PlatformPlugin's
policy handler (v2 table in `Mac-5F9802EFE386AA28.plist`). The factors include `StandbyDisabled`
(`evidence/sleep-policy-history.txt`). In xnu, `getSleepTypeAttributes(7) = 0`, so type 7 never sets up hibernation.
Consequences:
- **hibernatemode 3** (safe sleep): if the platform keeps returning type 7, no image is ever written, so mode 3 is a
  harmless no-op. If it returns type 3, AppleACPIPlatform would try S3, which doesn't exist. **Unknown, so don't use mode 3 until it has been logged.**
- **hibernatemode 25**: xnu adds `kIOPMSleepFactorHibernateForced` (`IOPMrootDomain::evaluateSystemSleepPolicy`). The
  expected result is type 4 (hibernate), which means image, then S4. **Unverified.** The test reads the `sleep params` line.
- **standby / autopoweroff** (Apple's "Deep Idle/S3 for N hours, then hibernate"): on Intel Macs the SMC wakes the
  machine at `standbydelay` (`ecWakeTimer`), and VirtualSMC has no such timer. `autopoweroff` isn't even offered
  (`pmset -g cap`). The only route is HibernationFixup's auto-hibernate (`hbfx-ahbm`, RTC alarm). Its policy hook
  explicitly treats `kIOPMSleepTypeDeepIdle` as a candidate to convert. See stage B: speculative.

## 3. GPU stack and restore (analysis, **not proven**)

- Before 12-14, `XeGfxFramebuffer::setPowerState` was a no-op. samwu07's MTL repo says hibernation "fails the same way,
  because XeGfx cannot pick up a GPU that was reset". **That blocker is gone in this build:** fbwake v3 registers framebuffer PM, and
  xg_pm v2 runs i915's own `dev_pm_ops`. `xg_pm_set_power()` has no sleep-type gating, so an S4 runs the same
  suspend/resume as Deep Idle.
- On resume, `xg_i915_pm_resume()` calls i915 `resume_early` and `resume`, the same functions Linux i915 uses after S3 and after a hibernation
  restore (`i915_pm_restore*` → `i915_pm_resume*`). No display DMC is loaded, so i915 fully de-initialises and re-initialises the display
  core even for s2idle. The restore differs from Deep Idle in three ways: the GPU went through a cold POST, GOP lit pipe A, and the
  GGTT holds the firmware's entries. i915's resume reads the hardware state back and sanitises it, the GuC is reloaded by `intel_gt_init_hw`, and
  `xg_flip_pm_restore()` rewrites the hand-written GGTT PTEs.
- Untested risks: GT1 media (HuC/GSC reload after a power loss; not even tested after an S0ix wake since GT1 was enabled 12-15 03:50),
  the boot.efi progress screen drawing into a stale framebuffer address (a cosmetic "glitch on first wake" is common, see sources), ForbiddenItlwm firmware reload,
  VoodooI2C LPSS context, and the HP EC after `_PTS(4)`/`_WAK(4)`. If the GPU runs clamped at 100 MHz after resume, run `sudo sysctl debug.hpecwake.replay=2`.
- XeGfxResident joins the power tree 60 s after boot. Don't hibernate in the first 2 minutes after a boot.

## 4. What is staged

| File | What |
|---|---|
| `kexts/HibernationFixup.kext` | acidanthera **1.5.4 RELEASE**, official binary (not rebuilt). Zip sha256 `89f50c51…b8ae` = GitHub asset digest (`evidence/hbfx-1.5.4-release.json`). Binary `b188829d…`. x86_64, needs Lilu ≥ 1.2.4 (EFI has 1.7.3), declares Tahoe support (`KernelVersion::Tahoe`, "constants for macOS 26") |
| `kexts-debug/HibernationFixup.kext` | 1.5.4 DEBUG (`e89b16e2…`), only for `--debug-log` (`-hbfxdbg`) |
| `make-config.py` | edits a config copy: adds the kext (Kernel>Add index 19, after RestrictEvents, before VirtualSMC), `HibernateMode=NVRAM`, boot-arg `hbfx-ahbm=65`; `--off` reverts exactly (checked: off(on(live)) == live) |
| `install.sh` | applies make-config.py to **both EFI/OC and EFI/OCXE** (identical today), backs up to `~/hackintosh/backups/config-*-prehib-<ts>.plist`, copies the kext, runs ocvalidate; `--off`, `--dry-run`. No sudo. OCSAFE/OCGOP untouched |
| `check-hib.sh` | read-only: `boot` (after the reboot), `mark` (before a test), `resume` (after a test) |
| `config-diff.txt` | the whole config change, PlatformInfo excluded |
| `evidence/` | pmset/ioreg/NVRAM key names before, sleep policy history, RTC log, DSDT S-states, OC log lines |

`hbfx-ahbm=65` = `EnableAutoHibernation(1)` + `DoNotOverrideWakeUpTime(64)`. This is the smallest value that makes 1.5.4 hook
`IOHibernateSystemSleep` (B4). With bit 64 it doesn't hook `setMaintenanceWakeCalendar` or the AppleRTC alarm. Its
X86PlatformPlugin hook passes the platform's answer through unless `hibernatemode == 3` **and** standby is on. Neither is the case
in stage A, so Deep Idle behaviour stays the same. The IOPCIFamily dehibernate patch stays at its default (on).

Validation: `ocvalidate` 1.0.8: "No issues found" for the staged config and for the reverted one. `install.sh --dry-run`
passes for OC and OCXE.

## 5. Install (one change, one boot)

Prerequisites (user):
1. Write down the BIOS settings (F10), in case the CMOS gets reset (005).
2. Do one normal lid sleep and wake on the current EFI, then run `~/hackintosh/tools/vtcheck/vtcheck2`. GT1 has to survive an S0ix
   resume before a harder cold-POST resume makes sense.
3. At least 35 GB free on the Data volume. Save all work.

Install (main session, no sudo): `zsh ~/hackintosh/usb/hibernation-20261215/install.sh`, then reboot (default entry).
Then run `zsh ~/hackintosh/usb/hibernation-20261215/check-hib.sh boot`. Expect: HibernationFixup loaded, `hbfx-ahbm=65` in boot-args,
pmset unchanged, OC log `Translated HibernateMode NVRAM to 2`. This step alone changes nothing about sleep: hibernatemode is still 0.

## 6. Test plan (USER runs the sudo pmset commands)

Current values (record; full dump in `evidence/pmset-before.txt`), the same on AC and battery:
`hibernatemode 0`, `standby 0`, `standbydelaylow 10800`, `standbydelayhigh 86400`, `highstandbythreshold 50`,
`hibernatefile /var/vm/sleepimage`, `powernap 0`, `sleep 0`, `tcpkeepalive 0`, `proximitywake 0`, `lowpowermode 0`. There's no `autopoweroff` on this
platform. No /var/vm/sleepimage.

**Test A1: explicit hibernation, on AC, work saved, ≥ 2 min after boot**
```
zsh ~/hackintosh/usb/hibernation-20261215/check-hib.sh mark
sudo pmset -a hibernatemode 25          # standby stays 0
pmset sleepnow                          # or Apple menu > Sleep / close the lid
```
Expected: screen off, 10-60 s of disk writing, then the power LED goes **off** (S4). Wait 15 s and press power. The OC picker appears;
pick the normal macOS entry. boot.efi shows a restore progress bar, then the desktop comes back with apps open.
Then run `zsh ~/hackintosh/usb/hibernation-20261215/check-hib.sh resume`. Pass means all of these:
- `RESULT: same kernel session` (boottime unchanged, same WindowServer pid)
- `sleep params v2, type 4`
- `IOHibernateState` showed 2 / `kern.hibernatecount` went up
- `debug.xegfx_pm` resume rc 0, wedged 0x0
- the OC log shows `NVRAM hibernation is 1`

Then revert immediately:
```
sudo pmset -a hibernatemode 0
sudo rm -f /var/vm/sleepimage
```

How to read the outcomes:
- `type 7` and the laptop just Deep Idles: the platform ignores HibernateForced under Deep Idle. Harmless. Hibernation then needs stage B or a policy hook (new work).
- Power off, then a **cold boot** (session lost): the key was not handed over. Check whether the OC log says `NVRAM hibernation is 0` and whether `boot-image` existed. Unsaved work is lost, nothing else.
- Restore hangs or the screen stays black: see Rollback. Next boot, retry once with `install.sh --discard-map` (one change, then `--no-pci-patch` on another boot).
- Restores but the GPU is black or wedged: XeGfx can't do a cold-POST resume. Capture `debug.xegfx_pm` + the log, then revert. That would be the "impossible with this GPU stack, for now" proof.

**A2:** repeat A1 twice more: once on battery, and once as a second hibernation in the same session (a known "black screen on
the 2nd cycle" pattern). Also note in A1 whether the laptop **powered itself on**. A calendar or user wake alarm (`Wake Requests` in
`pmset -g log`) can wake an S4 machine through the RTC.

**Practical use once A passes**: `sudo pmset -b hibernatemode 25`. Lid-close on battery then hibernates (0 W), and AC keeps Deep Idle. Revert
with `sudo pmset -b hibernatemode 0`. `sleep-mode.sh on` resets everything to 0 and deletes the sleepimage. Low Power Mode is not touched by any of this.

**Stage B (speculative, only after A passes 3×): standby emulation** (Deep Idle, then hibernate after N hours on battery).
Boot-arg `hbfx-ahbm=2565` (1 + 4 WhenExternalPowerIsDisconnected + 2560 = 10 % capacity threshold) instead of 65, then
`sudo pmset -b hibernatemode 3 standby 1 standbydelaylow 3600 standbydelayhigh 3600`. Danger: with mode 3 + standby the platform's
own answer may stop being type 7 (S3 attempt on S3-less firmware). Check the first sleep's `sleep params` line right away. Revert:
`sudo pmset -b hibernatemode 0 standby 0 standbydelaylow 10800 standbydelayhigh 86400` and boot-arg back to 65.

## 7. Rollback

- pmset: `sudo pmset -a hibernatemode 0 && sudo rm -f /var/vm/sleepimage`
- EFI: `zsh ~/hackintosh/usb/hibernation-20261215/install.sh --off`, or copy `~/hackintosh/backups/config-{OC,OCXE}-prehib-<ts>.plist` back and delete
  `EFI/{OC,OCXE}/Kexts/HibernationFixup.kext`.
- Hung restore / boot loop: hold power 10 s, then power on. OC has already erased `IOHibernateRTCVariables`, so the next boot is a cold boot
  (image discarded). If not: **F9 → Boot from EFI file → EFI/OCSAFE/OpenCore.efi** (HibernateMode None, no HibernationFixup), then cold boot and run the
  pmset revert. Last resort: OC picker "Reset NVRAM". This also wipes user-set keys (`xegfx-media-gt`, `xegfx-vt-oop`); re-set them afterwards.
- CMOS reset (005): restore the BIOS settings you wrote down, and set the date and time.

## 8. Risks

| Risk | Likelihood | Effect / mitigation |
|---|---|---|
| Corrupt or unusable sleepimage | low | boot.efi or the kernel rejects it and the laptop cold boots. Only the session is lost; APFS was synced before the image write |
| **Booting another macOS / Recovery that mounts the Data volume read-write while an image is pending, then resuming** | user-controlled | **can corrupt the filesystem**. After a hibernation, boot the same macOS only; to throw the image away, cold boot through OCSAFE first |
| Restore hang / boot loop | medium (GPU) | picker stays visible (`HibernateSkipsPicker=false`), key is single-use, OCSAFE fallback |
| XeGfx black/wedged after restore | unknown | reboot. That is the proof the GPU stack can't resume from cold yet |
| CMOS 005 | low (path has no CMOS writes, see §1) | BIOS settings noted |
| Disk full / SSD wear | low | 16-32 GB written per hibernation; use only mode 25 on demand, not mode 3 on every sleep |
| Unexpected power-on from S4 (RTC alarm) | unknown | watch in A1/A2 |

## 9. Proven vs speculative

**Proven:**
- B1-B5.
- `_S4` exists.
- Native NVRAM persists.
- No CMOS writes on the NVRAM path (OC source, OC log, AppleRTC single bank).
- Every past sleep was type 7 with no hibernation setup.
- HBFX 1.5.4 needs an `hbfx-ahbm` bit to hook the NVRAM copy.
- The staged config validates and reverts exactly.
- The kext matches the GitHub asset digest.

**Speculative:**
- that mode 25 yields type 4 under Deep Idle;
- that XeGfx, GT1, Wi-Fi, LPSS and the EC survive a cold-POST restore;
- stage B behaviour;
- no RTC self-wake from S4.

## 10. Upstream note (S0ixStandby)
labrouss/S0ixStandby has 2 commits after the installed 0.10.2 (da6a218): 0.10.3 `67bc6d0` and 0.10.4 `8b559fc` (2026-12-14):
`-s0ixsataslumber` (SATA link Slumber for the halt, Dynabook/Tiger Lake AHCI) and docs for `-s0ixtpmidle` (#22). Not relevant
here (NVMe boot drive, no SATA). Nothing changed in hibernation: `docs/HIBERNATION-FALLBACK.md` is the same, and its "next attempt" (AppleRtcRam +
rtc-blacklist) addresses an 8-byte RTC range that this machine doesn't have.

## Sources
- HibernationFixup README / boot-args: https://github.com/acidanthera/HibernationFixup. Release 1.5.4: https://github.com/acidanthera/HibernationFixup/releases/tag/1.5.4. Commit 81eac62: https://github.com/acidanthera/HibernationFixup/commit/81eac62
- RTCMemoryFixup (0x80-0xAB = IOHibernateRTCVariables): https://github.com/acidanthera/RTCMemoryFixup
- OpenCore 1.0.8 Configuration (HibernateMode, HibernateSkipsPicker, DiscardHibernateMap, DisableRtcChecksum, AppleRtcRam, ResetHwSig): https://github.com/acidanthera/OpenCorePkg/blob/1.0.8/Docs/Configuration.tex. Hibernation detection: https://github.com/acidanthera/OpenCorePkg/blob/1.0.8/Library/OcBootManagementLib/AppleHibernate.c
- xnu sleep policy and Deep Idle attributes: https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/IOPMrootDomain.cpp. RTC variables and boot-image: https://github.com/apple-oss-distributions/xnu/blob/main/iokit/Kernel/IOHibernateIO.cpp
- S0ixStandby hibernation track (HP EliteBook 005 history): https://github.com/labrouss/S0ixStandby/blob/main/docs/HIBERNATION-FALLBACK.md
- samwu07 MTL XeGfx (hibernation fails without XeGfx suspend/resume): https://github.com/samwu07/xegfx-thinkbook14plus-mtl
- hibernatemode 25 with HibernateMode NVRAM on an iGPU, first-wake glitch: https://www.insanelymac.com/forum/topic/355419-90-solved-hibernatemode-25-successfully-working-on-intel-hd-630-igpu-but-glitch-issues-on-first-wake-screen/
- CMOS checksum after hibernation (ThinkPad X250, fixed only by a BIOS mod): https://www.insanelymac.com/forum/topic/359189-solved-strange-cmos-checksum-error-after-hibernation/
- Chrultrabook macOS hibernation guide: https://docs.chrultrabook.com/docs/installing/macos-hibernation
