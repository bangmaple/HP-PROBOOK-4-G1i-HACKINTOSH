# upstream-merge-20261220: upstream updates cherry-picked into our kext forks

Checked 2026-12-20 against each upstream's default branch (and every tag and branch). The method follows the
cherry-pick rule. First, find the upstream commit our fork is based on. Then list the upstream commits made since then.
Then cherry-pick them onto our tree, so that our own changes survive. Nothing is installed. This kit only stages files.

## Summary

| Kext (installed) | Upstream checked (HEAD) | Our base | New upstream commits | Result |
|---|---|---|---|---|
| **S0ixStandby** HP 10d 0.10.51 `68b47f9b` (OCXE); stock 0.10.5 `a882c650` (OC) | labrouss/S0ixStandby `3c0864c` 2026-12-19 (0.10.11) | `10e6f15` (0.10.5), proven | 6 | **Merged: 0.10.61 `29028251`** (upstream 0.10.11 + HP 10d, our delta byte-identical) |
| RealtekRTL8111 hp3 `a4188850` | Mieze/RTL8111_driver_for_OS_X `a3dad34` 2025-12-14 (v3.0.0 build 3.0.4) | `a3dad34` | 0 | Nothing to take. Keep hp3 |
| CpuTopologyRebuild A2 2.2.1 `60acc39d` | change-48 Honor A2 `a5f8ced` 2026-12-08; b00t0x `fe58fd8` 2025-02-11 | Honor A2 `a5f8ced` (already contains b00t0x 2.0.2; same Changelog) | 0 | Nothing to take. Keep A2 2.2.1 |
| IntelHybridCores 0.5.4 fgpick `223863a3` | rodgod-rr/IntelHybridCores `6d2631b` 2026-12-13 (code last changed in `28251a0`, 0.5.1) | `6d2631b` | 0 | Nothing to take. Keep 0.5.4 |
| VoodooHDA_BL x3m `51560e47` | CloverHackyColor/VoodooHDA `d9e642d` 2026-10-23 | `b320ac9` (3.7.0) | 1: `d9e642d` only changes the Xcode version to 3.7.1 (we don't build with Xcode, and ours is 3.7.3). The side branches (4.0.1, zdev, copilot/*) are older than our base | Skip. Keep x3m |
| SMCSuperIO 1.3.9d1 `fb556103`, SMCBatteryManager 1.3.10d5 | acidanthera/VirtualSMC `ebea726` 2026-12-06 | `ebea726` (both forks) | 0 | Nothing to take |
| VirtualSMC / SMCProcessor / SMCLightSensor 1.3.9 (stock Dortania build of `b5c62c2`) | `ebea726` | `b5c62c2` | 1: `99e1233` adds the NCT6701D ID to SMCSuperIO's plist only (the HP has no Super I/O chip, and it doesn't touch these three kexts). The latest tagged release is 1.3.8, older than the installed build | Skip |
| ECEnabler 1.0.6 (official) | 1Revenger1/ECEnabler `29dcde7` 2025-06-13 (= 1.0.6) | 1.0.6 | 0 | Current |
| DeepIdleInputWake 1.1.1 | part of labrouss/S0ixStandby. Its directory last changed in `b86bb1b` (1.1.1, 2026-12-02) | 1.1.1 | 0 | Current |
| ArlDmic 1.0.1 (OCXE) / 1.0.0 (OC) | Fromnowon/ThinkBook-14-G7-IAH-Hackintosh `2d95c35` 2026-12-10 | `2d95c35` + our 1.0.1 diagnostic patch | 0 | Nothing to take |

Not checked, as instructed: ForbiddenItlwm, BTLEAdvFixup, ThinkBookHWPFix, HPECWake, SMCHPSensors, IPIProbe.

Installer: `bash install.sh status`, `bash install.sh s0ix [ocxe|oc|both]`. Rollback: `bash rollback.sh s0ix [ocxe|oc|both]`.

---

## S0ixStandby 0.10.61 (= upstream 0.10.11 `3c0864c` + HP 10d)

**Base proof.** I checked out upstream `10e6f15` (0.10.5) and copied our 10d tree (`~/hackintosh/src/sleep-deep-review/s0ix-p10d`) over it.
The only differences are our own patches: S0ixArl/S0ixArlTables.h/S0ixKbd/S0ixTcss (new files), S0ixStandby.cpp/.hpp,
S0ixPci.cpp, Info.plist, Makefile, VERSION and 3 app Swift files. No upstream file is missing. Our patches never touch
`S0ixEcFilter.cpp`.

**Reproducibility gate (passed).** That tree, built with a private MacKernelSDK clone at `3f75008`, gives
`68b47f9b9b90…`. That is byte-identical to the installed `EFI/OCXE/Kexts/S0ixStandby.kext`, and Info.plist is identical too. (The shared
SDK at `~/hackintosh/src/S0ixStandby/MacKernelSDK` has its `libkmod.a` deleted in its working tree. I did not touch it, and used a clone instead.)

**Upstream commits since the base.** All 6 cherry-picked with `-x`. The only conflict was `VERSION`.

| Commit | Content | Verdict |
|---|---|---|
| `9bf5b6a` 0.10.6 | `-s0ixsataslumber` falls back to Partial and records the port registers | take. This machine has no AHCI (NVMe only), so the code never runs here. Taken to keep the fork in step with upstream |
| `de01e73` 0.10.7 | SATA snapshot at the start of wake, effective DevSleep timeout | take. Skipped at runtime when there is no AHCI controller |
| `29cb076` 0.10.8 | Cannon Point plist maps: NPK_VNN/Fuse non-blocking | take. Plist data for Comet/Cannon Lake only. The ARL tables are unchanged |
| `4861d32` 0.10.9 | early-wake SATA readout: PCI Command, raw CAP | take. Inert here |
| `6d0bb16` 0.10.10 | no bogus residency after a hibernation resume, new property `Last cycle resumed from hibernation` | **take**. This changes the HP: residency is now added only for Deep Idle cycles. After a resume from hibernation, it reports 0 instead of a ~513,000 s wrapped value. Hibernation was removed here on 12-18, so this only matters if it comes back |
| `3c0864c` 0.10.11 | EC filter drains and replays pending EC queries on non-EC wakes (PR #31), stops filtering if a drain can't finish (exit "EC pending"), checks the thread_call allocation, new property `EC replay result` | **take**. This applies to us: OCXE runs `-s0ixecfilter s0ixecignore=09`. Today an EC query that is queued when another source wakes the machine (power button, lid, RTC) is left unread. Now it is read inside the same interrupts-off loop, within the old 8-transaction delay budget (≤ 32 queries), and its `_Qxx` runs from the existing replay thread call after wake |

**Vetting.** No upstream commit adds mp_rendezvous, mp_cpus_call, a timer or any new periodic work. The new EC drain runs in the same
interrupts-off active-action loop as before, with the same polling budget. `nm -u` of the new binary is identical to 68b47f9b, so it has no new kernel imports.
New strings found in the binary: `EC replay result`, `Last cycle resumed from hibernation`, `EC pending`. Our strings are still present: `Keyboard light`,
`dispoffearly`, `s0ixl12`. No boot-arg was added or renamed.

**Our changes preserved.** `hp-merged-vs-upstream-0.10.11.patch` (merged tree vs upstream 0.10.11) and
`hp10d-vs-upstream-0.10.5.patch` (10d vs upstream 0.10.5) have identical +/- lines. The only difference is the VERSION line
(0.10.51 -> 0.10.61). So the ARL C-state meter fix, TCSS D3cold (07/08), IOE LTR (09), keyboard light and early display-off on
graphics-capability removal (10c/10d), `-s0ixl12`, `-s0ixnogpureset`, `-s0ixkbdprobe`, `-s0ixdispoffearly` and the PCI changes all carry over unchanged.
The S0ixStandby.app Swift changes are kept in the source tree, but no app is built or shipped here.

**Version.** `0.10.61` is a valid kext version (each field ≤ 99) and higher than the installed 0.10.51. It means upstream 0.10.11 + HP 10d.

**Files.**
- `S0ixStandby/S0ixStandby.kext`: binary sha256 `290282517618acccc35b4345b6e748ae9035589124d58d4d1d276613a68563c8`, Info.plist `7ea36253c5b2f7ee…`
- `S0ixStandby/upstream-0.10.6-0.10.11-onto-hp10d.patch`: the 6 upstream commits as applied onto ours (format-patch)
- `S0ixStandby/hp-merged-vs-upstream-0.10.11.patch`: our full delta on top of upstream 0.10.11
- `S0ixStandby/hp10d-vs-upstream-0.10.5.patch`: our delta before the merge, for comparison
- `S0ixStandby/build.sh <empty dir> [upstream]`: fresh clone of `3c0864c` + `git apply` our delta + SDK `3f75008`. **Ran from a fresh clone: same sha.** Two clean builds in the work tree also gave the same sha.
- Work tree with history (base, HP commit, 6 picks, version): `~/hackintosh/src/upmerge-20261220/S0ixStandby` (branch `hp`)

**What changes on this machine.** In practice, one behaviour change: the EC drain/replay on non-EC wakes. The residency fix only matters after a hibernation resume, and hibernation is off here.
Everything else is either inert here (SATA, Cannon Point) or unchanged.

**Risk.** Low to medium. The EC drain is new code that runs with interrupts off at wake. Upstream's worst case is 16 × 2000 × 10 µs ≈ 0.3 s, the same
budget as before. It is tested upstream on Dynabook and in 20 host unit cases, but it is unproven on this HP EC. If the drain fails, the filter falls back to the normal ACPI wake path (exit
`EC pending`). The kill switch is the existing one: remove `-s0ixecfilter`.

**Install (one change per boot).**
1. `bash install.sh s0ix` (OCXE only, the profile that has 10d). It checks the installed sha is 68b47f9b, backs the kext up to
   `~/hackintosh/backups/upstream-merge-20261220/`, swaps the bundle and runs ocvalidate. config.plist is not edited.
2. Reboot into OCXE. Check: `ioreg -r -c S0ixStandby -d1 | grep -E '"Version"|EC filter|EC replay|hibernation'` shows 0.10.61 and the EC filter on.
   Sleep once on battery and wake with the power button or lid. `EC replay result` should show `#n: k methods, 0 failed`.
3. Optional: `bash install.sh s0ix oc` updates the OC profile from stock 0.10.5 to 0.10.61. That is a bigger jump: it also brings the
   whole HP 10d delta to OC, although its flags are absent from the OC boot-args, so most of it stays inert. Do it only if you want both profiles identical.

The scripts were tested on a scratch copy of OC+OCXE. They covered install, re-install (refused as already installed), status, and rollback of both profiles. The restored
kexts were byte-identical to the live ones, and ocvalidate was clean at every step.

**Rollback.** `bash rollback.sh s0ix [ocxe|oc|both]` restores the last backup made by install.sh. If no backup record exists, OCXE falls back to the
10d build at `~/hackintosh/src/sleep-deep-review/s0ix-p10d/build/Release/S0ixStandby.kext` (68b47f9b). From the
OpenCore picker, choose OCSAFE/OCGOP (F9) if OCXE does not boot.
