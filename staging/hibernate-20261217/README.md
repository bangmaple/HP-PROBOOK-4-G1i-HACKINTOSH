# Hibernation (safe sleep to disk), HP ProBook 4 G1i: staged 2026-12-17

Status: **staged, not installed, never tested on hardware.** Nothing was written to OCBOOT, NVRAM or pmset.
This kit supersedes `usb/hibernation-20261215` (same kext and config logic, with the proofs in its README §1-3). What's new here: OCXE-first
install, configs re-made from the 12-17 EFI (after acpi-split, with OC and OCXE now different), and a **disk-space gate**.

## 0. Short answer

- **Not now: the disk is too full.** The APFS container has **16.6 GB free (15 GiB in `df`)**. xnu preallocates `/var/vm/sleepimage` at
  **at least 16 GiB (17.18 GB)** (`Hibernate File Min` on IOPMrootDomain = 17179869184). If it can't, hibernation is aborted and the
  machine just Deep Idles. So hibernation cannot even start today. Running that close to full is also bad for swap and APFS.
- **Free-space target: ≥ 36 GiB free (RAM 32 GiB + 4 GiB), about 39 GB in Finder.** That means freeing about 21 GiB. The hard floor is about 20 GiB
  (`MIN_FREE_GIB=20`): 16 GiB minimum file + xnu's 1 GiB reserve + slack. Use that only if you accept that a heavily used 32 GB session may
  not fit.
- The image **can't live on another volume**. `man pmset`: "hibernatefile may only point to a file located on the root volume". All macOS
  volumes share one container anyway, and the Windows NTFS partition is unusable. The only options are to free space, or to grow the container
  (shrink Windows; a manual job, out of scope).
- **Prepared now (safe to install today):** the EFI half (HibernationFixup 1.5.4 + `HibernateMode NVRAM` + `hbfx-ahbm=65`). With
  `hibernatemode 0` it changes no sleep behaviour. `pmset-hibernate.sh` refuses to turn hibernation on until the space gate passes.
- **Recommended mode once there's space: `hibernatemode 25` on battery only (`pmset -b`)**, standby 0. AC keeps Deep Idle (S0ix).
  Not mode 3, not standby/autopoweroff (§3).

## 1. Facts checked 12-17 (read-only)

| Item | Value | How |
|---|---|---|
| pmset | hibernatemode 0, standby 0, standbydelaylow 10800, standbydelayhigh 86400, highstandbythreshold 50, hibernatefile /var/vm/sleepimage, no sleepimage | `pmset -g`, `evidence/pmset-now.txt` |
| autopoweroff | not offered on this platform | `pmset -g cap` |
| FileVault | Off | `fdesetup status` |
| RAM / file min | 32 GiB / 16 GiB | `hw.memsize`, ioreg `Hibernate File Min`; `evidence/space-and-iopm.txt` |
| Free space | 16.6 GB unallocated in container disk1 (Data 86 % used); no local TM snapshots; swap 0 | `diskutil apfs list`, `tmutil listlocalsnapshots /`, `vm.swapusage` |
| ACPI | `_S4` present (`SS4=One`, SLP_TYP 6), `_S3` gated off (`SS3=Zero`), `_S5`=7 | `acpi-dump/dsl/dsdt.dsl` |
| RTC | still `RTC: Only single RAM bank (128 bytes)` this boot: SSDT-RTCFIX (Darwin-only 2-byte RTC `_CRS`) keeps AppleRTC out of CMOS 0x80+ | kernel log 12-17 00:31 |
| OC (both profiles) | `HibernateMode None`, `HibernateSkipsPicker false`, `DiscardHibernateMap false`, `AppleRtcRam false`, native NVRAM (`WriteFlash true`) | config read |
| HibernationFixup | 1.5.4 is still the newest release (2025-07-07; master `86a5f8a` adds only macOS 26 constants, already in 1.5.4) | GitHub API |

Since the RTC is still single-bank, the 12-15 blocker analysis still holds. The hibernation key (`IOHibernateRTCVariables`) has to reach
boot.efi through NVRAM: HibernationFixup copies it there, and OC `HibernateMode NVRAM` reads it. HBFX 1.5.x hooks that copy only when
`hbfx-ahbm` is set, so `hbfx-ahbm=65` = auto-hibernate bit 1 + DoNotOverrideWakeUpTime 64 (no RTC alarm hooks). This path makes **no CMOS writes**,
so it doesn't touch the BIOS-checksummed bytes (POST error 005). Other options weren't used: `HibernateMode Auto/RTC` (writes CMOS),
`AppleRtcRam`, RTCMemoryFixup (not needed: AppleRTC can't reach 0x80+ at all).

## 2. Free-space maths (xnu source, `IOHibernateIO.cpp` + `kern_symfile.c`, main)

- Intel: `setFileSizeMin = max(Hibernate File Min (16 GiB), 1.06 × in-use pages × 50 % + bitmaps + 2 screen previews)`, and `setFileSizeMax = setFileSizeMin`.
- `kern_open_file_for_direct_io` calls `vnode_setsize(size)`. ENOSPC at the minimum leads to `IOPolledFileOpen` error, then "hibernate setup failed", and the machine sleeps without an image.
  The 1 GiB `kIOHibernateDiskFreeSpace` reserve is respected only above the minimum.
- 32 GiB RAM, fully in use: estimate ≈ 17 GiB, so the file is 16-18 GiB. **Target 36 GiB free** leaves the same headroom again for swap, updates and APFS.
  The gate in `pmset-hibernate.sh` checks `df /System/Volumes/Data` (shared container) against that target.

## 3. Mode choice

| Option | Verdict |
|---|---|
| `hibernatemode 25` (image, then ACPI S4 soft-off) | **Recommended**, battery only. xnu adds HibernateForced. `_S4` exists, so it doesn't depend on S0ix. Unverified: that the X86PlatformPlugin policy gives type 4 instead of Deep Idle type 7 (the test reads `sleep params`). |
| `hibernatemode 3` (safe sleep) | **No.** Every sleep here is `sleep params v2, type 7` (Deep Idle). xnu type 7 has no hibernate attribute, so no image gets written (no-op). If the policy instead returns type 3, AppleACPIPlatform would try S3, which doesn't exist. |
| `standby` / standbydelay* | **No.** On real Macs the SMC timer wakes the machine to write the image. VirtualSMC has no such timer, and Deep Idle + standby is unproven. `autopoweroff` isn't offered. |
| Deep Idle, then hibernate after N h (stage B) | Speculative: HBFX auto-hibernate `hbfx-ahbm=2565` (bit 1 + 4 on-battery + 10 % threshold). Its policy hook converts Deep Idle only with mode 3 + standby, which hits the S3 risk above. Only after mode 25 passes 3×. Not staged as a script on purpose. |

## 4. GPU / devices on resume (analysis, not proven)

A restore = cold POST, then OC, then boot.efi reads the image, then the kernel resumes. No KC gets linked, and XeGfx (Aux KC / L/E) comes back from the image. XeGfx PM
(fbwake v3, xg_pm v2) runs i915 `resume_early`/`resume` with no sleep-type gating, the same path Linux uses after a hibernation restore.
Risks: GOP lit pipe A, the GGTT holds firmware entries, GT1 HuC/GSC reload, ForbiddenItlwm firmware reload, VoodooI2C LPSS context, HP EC after `_PTS(4)/_WAK(4)`.
A "garbled first frame" is a common cosmetic issue. GPU clamped at 100 MHz after resume: `sudo sysctl debug.hpecwake.replay=2`.

## 5. Files

| File | What |
|---|---|
| `kexts/HibernationFixup.kext` | acidanthera 1.5.4 RELEASE, official binary, re-downloaded and checked 12-17: zip `89f50c5118e6…b8ae` = GitHub asset digest; binary `b188829d…`. Bundle `as.lvs1974.HibernationFixup`, Lilu ≥ 1.2.4. Not a replacement for one of our kexts, so the cherry-pick rule doesn't apply. |
| `kexts-debug/` | 1.5.4 DEBUG `e89b16e2…` (`--debug-log`, boot-arg `-hbfxdbg`) |
| `make-config.py` | builds the change on a copy of the live config. Kext after RestrictEvents, before VirtualSMC (index 20 on OCXE). `--off` reverts exactly: off(on(live)) == live checked for OC and OCXE 12-17 |
| `install.sh` | per profile, **OCXE by default**. OC refuses until OCXE has it. Backs up, checks the kext sha and that boot-args < 1015, ocvalidate, `--off`, `--dry-run` |
| `pmset-hibernate.sh` | **user-run**, the only thing that calls `sudo pmset`. `check` (default, read-only), `test`, `battery`, `undo`, `selftest`. Gates: space, HBFX loaded, hbfx-ahbm live, uptime ≥ 120 s |
| `check-hib.sh` | read-only: `boot`, `mark`, `resume` (same kernel session? sleep type, IOHibernateState, XeGfx PM, OC log lines) |
| `config/OCXE.config.plist`, `config/OC.config.plist` | reference copies of the result, **PlatformInfo identifiers blanked** (model and memory status kept so ocvalidate passes). Never copy them to OCBOOT. |
| `config/config-diff.txt` | full diff: +Kernel/Add HibernationFixup, Misc/Boot/HibernateMode None→NVRAM, boot-args + `hbfx-ahbm=65` (OCXE 732→745 bytes, OC 612→625) |
| `blank-platforminfo.py` | makes the blanked copies |

Validation (ocvalidate 1.0.8): the live-based results for OC and OCXE: "No issues found". The blanked copies: "No issues found". `install.sh OCXE --dry-run` and
`OC --dry-run`: OK. `pmset-hibernate.sh selftest`: OK. `check` today: space NOT ENOUGH (15 vs 36 GiB), HBFX not loaded. Correct.

## 6. Install (main session; one change per boot)

Prerequisites: write down the BIOS (F10) settings in case of a CMOS reset. Do a normal lid sleep/wake first and confirm the GPU is fine.
1. `zsh ~/hackintosh/usb/hibernate-20261217/install.sh` (OCXE). Reboot into **OCXE**. Then `zsh …/check-hib.sh boot`. Expect: HibernationFixup loaded,
   `hbfx-ahbm=65` in boot-args, the OC log says `HibernateMode NVRAM`, pmset unchanged. Sleep behaviour is unchanged (hibernatemode still 0).
2. Use it a day (Deep Idle sleep/wake as usual). Then `zsh install.sh OC` and reboot into OC.
3. Free space until `zsh pmset-hibernate.sh` says `space: OK`.

## 7. Test (USER, on OCXE first, AC, work saved, ≥ 2 min after boot)

```
zsh ~/hackintosh/usb/hibernate-20261217/pmset-hibernate.sh test     # gates, then: sudo pmset -a hibernatemode 25
zsh ~/hackintosh/usb/hibernate-20261217/check-hib.sh mark
pmset sleepnow
```
Expect: 10-60 s of disk writing, then the power LED goes **off**. Wait 15 s and press power. In the OC picker, choose the same macOS entry (OCXE). You see the restore progress, then
the desktop with apps still open. Then:
```
zsh ~/hackintosh/usb/hibernate-20261217/check-hib.sh resume
ls -la /var/vm/sleepimage
zsh ~/hackintosh/usb/hibernate-20261217/pmset-hibernate.sh undo     # sudo pmset -a hibernatemode 0 standby 0 standbydelaylow 10800 standbydelayhigh 86400 highstandbythreshold 50; sudo rm -f /var/vm/sleepimage
```
Pass = `RESULT: same kernel session` + `sleep params … type 4` + kern.hibernatecount went up + `debug.xegfx_pm` resume rc 0 + OC log `NVRAM hibernation is 1`.

How to read the outcomes:
- type 7 and the machine just Deep Idled: the platform ignores HibernateForced. Harmless. Needs a policy hook (new work).
- `IOPolledFileOpen(…)` / "hibernate setup failed": disk space. See §2.
- Power off, then a cold boot: the key wasn't handed over (check the OC log `NVRAM hibernation is 0`). The session is lost, nothing else.
- The restore hangs or stays black: hold power 10 s. The key is single-use, so the next boot is cold. Next boot, try `install.sh OCXE --discard-map`, then `--no-pci-patch` on a later boot.
- The restore works but the GPU is black or wedged: XeGfx can't come back from a cold-POST resume yet. Capture `debug.xegfx_pm` and the log, then undo.
Repeat on battery, and a 2nd hibernate in the same session. Only then: `zsh pmset-hibernate.sh battery` (= `sudo pmset -b hibernatemode 25`).

## 8. Rollback

- pmset: `zsh pmset-hibernate.sh undo` (the exact commands are above). This restores today's values.
- EFI: `zsh install.sh OCXE --off` / `zsh install.sh OC --off`, or copy `~/hackintosh/backups/config-<P>-prehib-<ts>.plist` back and delete `EFI/<P>/Kexts/HibernationFixup.kext`.
- Boot loop: F9 → EFI/OCSAFE/OpenCore.efi (HibernateMode None, no HBFX) = cold boot, then undo pmset. Last resort: OC "Reset NVRAM" (re-set the `xegfx-*` user keys afterwards).

## 9. Risks

| Risk | Note |
|---|---|
| **Disk full** | the main blocker today. The gate refuses below 36 GiB. A 16-18 GiB file + swap on a 15 GiB-free disk could stall the system |
| Restore with another macOS/Recovery mounting Data read-write in between | can corrupt the filesystem. After a hibernation, resume the same install only |
| XeGfx / GT1 / Wi-Fi / LPSS after cold POST | unknown, the main hardware question |
| Restore hang | key single-use, picker visible, OCSAFE fallback |
| CMOS 005 | low: the NVRAM path writes no CMOS, and AppleRTC is single-bank |
| SSD wear | 16-18 GB written per hibernation. On-demand / battery-only, not every sleep |
| S4 self power-on via RTC alarm | watch during the test |

## 10. Proven vs speculative

Proven: free space < the 16 GiB minimum file, `_S4` present / `_S3` absent, single-bank RTC, OC HibernateMode None now, HBFX 1.5.4 newest + sha,
staged configs validate and revert exactly, every past sleep was type 7.
Speculative: mode 25 gives type 4 under this platform policy; XeGfx and the other devices survive a restore; stage B.

## Sources
- xnu IOHibernateIO.cpp / IOHibernatePrivate.h / kern_symfile.c (file sizing, 1 GiB reserve, mode bits): https://github.com/apple-oss-distributions/xnu/tree/main/iokit/Kernel , https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/kern_symfile.c
- `man pmset` (hibernatefile on the root volume only; modes 0/3/25; standby/autopoweroff)
- HibernationFixup: https://github.com/acidanthera/HibernationFixup (release 1.5.4, commit 81eac62 ahbm gating)
- OpenCore 1.0.8 Configuration.pdf (HibernateMode, HibernateSkipsPicker, DiscardHibernateMap, ResetHwSig): https://github.com/acidanthera/OpenCorePkg/blob/1.0.8/Docs/Configuration.tex
- Earlier evidence and sources: `~/hackintosh/usb/hibernation-20261215/README.md` and `evidence/`
