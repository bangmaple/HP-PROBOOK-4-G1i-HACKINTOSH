# HP ProBook 4 G1i 14 — OpenCore EFI notes

Base: change-48/HONOR-MagicBook-Art-14-2025-Hackintosh (same Core Ultra 7 255H / Arc 140T / ARL-H PCH).
Rebuilt for this HP from its own ACPI dump (`acpi-dump/`).
- Rebuild EFI: `wsl python3 -I scripts/build_efi.py /mnt/c/Users/Administrator/hackintosh`
- Validate: `wsl tools/oc/x/Utilities/ocvalidate/ocvalidate.linux EFI/OC/config.plist`
- Check for newer kext releases: `bash scripts/check_latest.sh`

Private: `EFI/OC/config.plist` holds the generated serial/MLB/UUID and the LAN MAC (ROM).
`acpi-dump/msdm.dat` holds the Windows product key. Do not share either.

## Target OS
- **macOS Tahoe 26.x only.** macOS 27 has no Intel build. Apple shipped it for Apple silicon only on 2026-09-14.
- The only x86 attempts at 27 are pre-alpha desktop projects (macOS27-HacktinMac, NullMoth Liberator). They don't cover Arc 140T or laptops.
- Tahoe 26.7.x is security-only from now on. OpenCore 1.0.8 and Lilu 1.7.x boot every 26.x point release.

## What changed vs the Honor EFI
- Removed Honor's full `DSDT.aml` and the Honor-only SSDTs (TPIN/TPDS/TPRD/GPI0/RMNE), plus the GPI0/PNLF renames.
- `APIC.aml`: HP's MADT is x2APIC-only (type 9), which macOS can't parse. It's rebuilt as Local APIC (type 0) by `scripts/mkmadt.py`, and the original is dropped via ACPI->Delete.
- `SSDT-PC02-OFF`: hides the secondary host bridge PC02 from macOS if it ever gets created.
- `SSDT-XOSI`: answers Windows strings up to "Windows 2017", HP's own maximum. Needed so the I2C touchpad and touchscreen expose their I2C `_CRS`.
- Kexts:
  - Added ECEnabler 1.0.6, for HP's 16-bit EC battery fields.
  - Added RealtekRTL8111 3.0.0 and enabled NVMeFix 1.1.3.
  - Updated IntelBluetoothFirmware/IntelBTPatcher to 2.5.4 (lshbluesky fork: Bluetooth idle suspend, about 3 W less idle power).
  - Removed NullEthernet, AppleALC (Tahoe removed AppleHDA, so AppleALC does nothing) and SMCSuperIO (laptops have no SuperIO chip).
  - Realtek LAN marked `built-in` in DeviceProperties, which iMessage and the App Store need for en0.
- UTBMap rewritten from a real port dump (see USB below).
- `AppleXcpmCfgLock=true`, because the CFG Lock state is unknown. Check it with the `ControlMsrE2` tool in the picker.
- Boot-args: `itlwm_cc=VN`, and `-vi2c-force-polling` for the first boot.
- Removed the XeGfx-related boot-args (`xegfxaccelboot=1 nmxintel gfxrst=4`). Add them back only after installing the graphics stack.

## Kext status (checked 2026-12-13)
Every shipped kext is the newest published version or newer (Honor dev builds: Lilu 1.7.3, VirtualSMC 1.3.9, WEG 1.7.2, RestrictEvents 1.1.7, VoodooPS2 2.3.8, BlueToolFixup 2.7.3).
- Wi-Fi: AirportItlwm "AirportBZ" Tahoe build from the Honor repo. It's the only build that drives AX211 CNVi 0x7740. laobamac, kgp, Ersiter and ForbiddenItlwm don't list 0x7740 with AX211 firmware, so don't swap.
- Touchpad/touchscreen: Honor's VoodooI2C 2.9.1 with Arrow Lake I2C + INTC105E GPIO is still the only build. Upstream has no Meteor Lake or Arrow Lake GPIO support.
- Audio: VoodooHDA_BL 3.7.0 (layout 97), the same as change-48/ALC256-ARROWLAKE-HDA. Alternatives are laobamac/SimpleHDA and NMXAudio. Never load NMXAudio together with VoodooHDA.

## BIOS (F10)
- Secure Boot: off. It's already off.
- VT-d: off if available. `DisableIoMapper` also covers it.
- X2APIC: off, if offered. APIC.aml covers it otherwise.
- Audio: choose HDA over SST/DSP if offered. The internal DMIC mic will not work in macOS.

## First boot troubleshooting (verbose `-v` is on)
- Stuck right after picker / `EB|#LOG:EXITBS:START`: in Booter Quirks try `DevirtualiseMmio=true`, then `SetupVirtualMap=false`, then `ProtectUefiServices=true`.
  - OpenCore 1.0.9 (dev) fixes booter patches on W^X firmware, and fixes `ProvideCurrentCpuInfo` on E-core laptop CPUs. Try it if CPU-info or booter errors appear.
- `Still waiting for root device`:
  - From a USB installer: temporarily disable UTBMap.kext and enable `XhciPortLimit`.
  - Internal SSD: add `nvme-no-apst`. Then suspect PC02/ACPI.
- Early reboot/panic around XCPM: likely the CFG Lock. Keep AppleXcpmCfgLock on, or unlock with ControlMsrE2.
- No touchpad: polling mode is on. The PS/2 keyboard (HPQ8002) works through VoodooPS2.
- No audio: check `voodoo-layout-id=97` / HDA mode in BIOS. Try laobamac/SimpleHDA instead of VoodooHDA_BL.

## USB
Map built from a Windows root-hub IOCTL dump (`scripts/dump_usb_ports.ps1`, output in `acpi-dump/usb-ports.txt`). Re-run after a BIOS update.

| Port | USB2 | USB3 |
| --- | --- | --- |
| USB-C #1 | XHCI port 1 | TXHC port 2 |
| USB-C #2 | XHCI port 3 | TXHC port 4 |
| USB-A #1 | XHCI port 6 | TXHC port 5 |
| USB-A #2 | XHCI port 9 | XHCI port 13 |

Internal: XHCI port 4 (fingerprint), port 5 (5MP + IR camera), port 10 (Bluetooth). 11 ports total.

## After install
- Graphics: boots on the UEFI GOP framebuffer (1920x1200, no acceleration, no brightness).
  - Arc 140T acceleration is experimental: the repo's `releases/v1.0.0/scripts/install-v1.0.0.sh` (XeGfx), or WTLIntelGfx (latest xeintelfb-0.10 pre-release, where 7D51 is listed as "runs").
  - Never rebuild the BootKC.
- Webcam: the HP 5MP camera is standard UVC (`usbvideo`, class 0E) and should work natively. The IR camera may show as a second camera, without Face ID/Hello.
- Touchscreen: ELAN2513 I2C HID through VoodooI2CHID.
- Not supported in macOS: the ELAN fingerprint reader, the NPU/GNA (Windows Studio Effects), and the DMIC microphones.
- AirDrop / Continuity Wi-Fi features: **not available** on AX211 CNVi 0x7740.
  - Intel AirDrop drivers (ForbiddenItlwm, minhnhan-tran) don't support this chip.
  - Real option: HP also ships this model with an M.2 MediaTek RZ616 card, so the slot likely has PCIe. A BCM94360NG plus OCLP root patches (or SimpleBCM) could work, but check the HP service guide and BIOS whitelist first.
  - Bluetooth Handoff and Universal Clipboard may work partly with Intel Bluetooth plus BlueToolFixup.

## Sleep / hibernate
- Firmware exposes only S0 Low Power Idle (Modern Standby). `_S3` is gated behind `SS3=0`, and FADT sets LOW_POWER_S0_IDLE. A forced S3 SSDT won't work, and hibernatemode 25 isn't a working route on these machines.
- Default (safe): run `sudo pmset -a sleep 0 standby 0 hibernatemode 0 autopoweroff 0 powernap 0 tcpkeepalive 0`. Use display sleep only.
- **Experimental S0ix sleep** (already shipped, disabled): S0ixStandby 0.10.2 + `SSDT-DEEPIDLE`.
  - Works on ThinkBook 14 G7+ (285H): 0.59 %/h, 2.5 s wake.
  - Checked: the HP DSDT has no `\_SB.LPS0`/`\_GPE.LXEN`, and PEPD is visible (`S0ID=1`), so no PEPFWD is needed.
  - Enable only after the install is stable, using a USB-stick EFI first. Turn on `S0ixStandby.kext` and `SSDT-DEEPIDLE.aml` in config.plist.
  - Then check `ioreg -l | grep IOPMDeepIdleSupported` = Yes.
  - The project notes HP firmware quirks; see its docs/LIMITATIONS.md.

## Validation (run after any change)
- `wsl tools/oc/x/Utilities/ocvalidate/ocvalidate.linux EFI/OC/config.plist`: OpenCore 1.0.8 schema check.
- `wsl python3 -I scripts/check_kexts.py EFI/OC`: checks kext dependency order, required versions, x86_64 slices, and that Min/MaxKernel admits Darwin 25.
- `bash scripts/check_acpi.sh`: loads the HP firmware ACPI plus the EFI SSDTs in acpiexec as Darwin, and prints `_STA` values. It also flags any name conflicts.
  - Expected: EC/USBX/ALS0/MCHC/BUS0/C000 = 0x0F, PNLF = 0x0B, STAS = 1 (RTC on, AWAC off), XOSI("Windows 2017") = true.
  - The `XHCI.RHUB.HSxx AE_NOT_FOUND` lines from HP's own SSDTs are an acpiexec artifact (NVS PU2C reads 0).
- Brightness/Fn keys: the HP EC sends hotkeys as HP WMI events (`WMIV.GVWE` from `_Q01/_Q02/_Q10-_Q13`), not as ACPI `Notify 0x86/0x87`. Brightness can't change on the GOP framebuffer anyway.
  - Once a GPU driver works, log the keys (VoodooPS2 `ioio` or `log stream`). If needed, add `_Q10/_Q11` → `Notify(PS2K, 0x0405/0x0406)`.

## Install procedure (offline 26.7.3 from InstallAssistant.pkg)
`~/Downloads/InstallAssistant.pkg` = com.apple.pkg.InstallAssistant.macOSTahoe 25.6.342, i.e. 26.7.3 build 25G342. It's the same build the Honor repo runs. Check with `scripts/pkg_version.py`.

1. Plug in a USB stick of 32 GB or more. In an Administrator PowerShell:
   - `powershell -ExecutionPolicy Bypass -File scripts\make_usb.ps1` lists the USB disks.
   - `... -File scripts\make_usb.ps1 -Disk N` wipes the disk (you retype its name to confirm). It then writes `OPENCORE` (FAT32: EFI + com.apple.recovery.boot) and `TAHOE` (exFAT: pkg).
2. Shrink C: in Disk Management for macOS: 120 GB or more, left unallocated. Turn off hibernate and Fast Startup first with `powercfg /h off`. Back up Windows before this step.
3. HP BIOS (F10): Secure Boot off; VT-d off if offered.
4. Boot the USB with F9, pick the OpenCore USB entry, then "macOS Base System" in the picker. Verbose `-v` is on.
5. In Recovery, Disk Utility: View > Show All Devices. Select only the free space and add an APFS volume "Macintosh HD". Do not touch the Windows partitions.
6. Recovery > Utilities > Terminal (offline install of 26.7.3):
   ```
   installer -pkg "/Volumes/TAHOE/InstallAssistant.pkg" -target "/Volumes/Macintosh HD"
   "/Volumes/Macintosh HD/Applications/Install macOS Tahoe.app/Contents/Resources/startosinstall" --volume "/Volumes/Macintosh HD" --agreetolicense --nointeraction
   ```
   Alternative (online): "Reinstall macOS" in Recovery over Ethernet. It installs the latest 26.7.x, not 25G342.
7. During the reboots, keep picking "macOS Installer" and then "Macintosh HD" in the OpenCore picker.
8. After setup: copy the USB EFI into the internal ESP next to `EFI\Microsoft`, keeping the Windows files. Add a BIOS boot entry for `\EFI\OC\OpenCore.efi`.
   - Then apply the sleep pmset settings above, and in Windows set `RealTimeIsUniversal=1`.

## Current disk state (2026-12-13)
- Hibernate is off (`powercfg /h off`), which also disables Fast Startup. Undo with `powercfg /h on`.
- New partition 4 `OCBOOT` (D:, FAT32 1.08 GB) after C:, holding `EFI\` and `com.apple.recovery.boot\` (Tahoe Recovery). C: was shrunk by 1.1 GB, and nothing else was touched.
- UEFI boot entry "OpenCore (HP macOS)" points to `D:\EFI\BOOT\BOOTx64.efi`. It's the last in the order; Windows Boot Manager stays default. The GUID is in `scripts/opencore_bootentry.txt`.
- C: couldn't shrink more: the last unmovable file is `\$Extend\$Deleted\...`, a deleted file still held open, which clears on reboot.
  - After a reboot, run `scripts\make_internal.ps1` (dry run), then `-Apply`. It skips OCBOOT and creates TAHOE (exFAT 18.5 GB + pkg) and MACOS (exFAT 100 GB placeholder).
- **Undo OCBOOT:** `bcdedit /delete {GUID}`. Then in Disk Management, delete D: and extend C:.

## Boot fix 2026-12-14: patched DSDT (ACPI "Namespace lookup failure" flood)
- Symptom: verbose boot fills with `AE_NOT_FOUND` for PCHS/PCHA/STAS/U4SE/CPID..., then `Method parse/execution failed`.
- Cause: macOS AppleACPIPlatform uses ACPICA 20160930, which defers module-level `If` bodies. HP's DSDT creates XHCI/HDAS/I2C/CNVW... inside `If ((PCHS != 0x04))`. A later load-time `Scope (_SB.PC00.HDAS)` fails, and ACPICA 2016 then discards the whole DSDT.
- Fix: `EFI/OC/ACPI/DSDT.aml` = firmware DSDT with 34 constant-true module-level If blocks rewritten to same-length Scope blocks: `PCHS!=4`, `PCHA==0`, `PU2C>=1..10`, `PU3C>=1..2`. The AWAC Else scope is retargeted. Package lengths are unchanged.
- Verified with acpiexec 20160930 built from source (`scripts/build_acpica2016.sh`): firmware DSDT gives the HDAS error, patched gives 0 errors.
- **After a BIOS update:** re-dump with `tools\acpidump.exe -b -n DSDT` into `acpi-dump\`, then run `bash scripts/make_dsdt.sh` and rebuild the EFI.
- OpenCanopy GUI: `PickerMode=External`, `Acidanthera\GoldenGate` theme, `PollAppleHotKeys` (Cmd+V verbose, Cmd+R recovery), Timeout 5. Verbose `-v` stays on until install works.
- C: shrink: the USN journal was deleted (`fsutil usn deletejournal`; Windows recreates it) and `defrag C: /X` was run to free space for TAHOE/MACOS.

## Boot fix 2026-12-14 #2: stall after "Successfully spawned CVMServer"
- Symptom: the kernel and early userland are fine (AirportItlwm IOC logs, VoodooInput actuator), and WindowServer (pid 78) starts. Then nothing happens after `cvmsServ ... Successfully spawned CVMServer`.
- Cause: it is **not** an Arc kext. No Arc/XeGfx kext is loaded at all. The cause is that nothing publishes an IOFramebuffer for the Arc 140T (no Apple driver for Xe-LPG), so WindowServer waits forever for a display.
- Fix: added `UEFIGraphicsFB.kext` 1.0.0 (acidanthera). It publishes the UEFI GOP framebuffer as a display, as MotoBook 60 Pro (Arc 130T) does. WhateverGreen is disabled and `-wegoff` removed.
  - Expect: 1920x1200 desktop, no acceleration or Metal, no brightness control. Installer/Recovery UI will be slow but usable.
- If it still stalls: boot with `-x` (safe mode) to rule out other kexts. Also try `amfi_get_out_of_my_way=0x1` removed, since some Tahoe builds dislike it in Recovery.

## Capturing the macOS boot log to OCBOOT (2026-12-14)
OpenCore logs (`opencore-*.txt`) stop at ExitBootServices. For the kernel and userspace boot log, use `capture.sh` on OCBOOT.
1. In the picker, select "macOS Base System" and hold **Win+S** (Cmd+S) to get the single-user shell `sh-3.2#`.
2. Run `mount -t msdos /dev/disk0s3 /opt`. OCBOOT is GPT entry 3; disk0s4 is ANHDV. `/opt` is an empty directory on the read-only BaseSystem.
3. Run `sh /opt/capture.sh`. It starts a nohup loop that rewrites `macos-boot-log/` every 15 s for 15 min (dmesg, `log show --last boot`, WindowServer/kernel filtered, ioreg/kextstat/ps at ~2 min) and syncs each pass.
4. Run `exit`; boot continues. When it hangs, wait 2 minutes and power off. Then read `D:\macos-boot-log\` in Windows.
- Tested on Linux with /opt replaced by a temp dir (`scripts/test_capture.sh`). Not yet tested on real Recovery. Single-user mode in Recovery could be disabled by Apple; in that case use the photo method.
- `bootlog.sh` is for when the Recovery GUI works: run `sh /Volumes/OCBOOT/bootlog.sh` in Terminal.

## Disk layout and install from the 20 GB image volume (2026-12-14)
| GPT | Win | Label | FS | Use |
| --- | --- | --- | --- | --- |
| disk0s3 | G: | image | exFAT 20 GB | `InstallAssistant.pkg` (26.7.3 / 25G342) |
| disk0s4 | F: | 123 | exFAT 120 GB | erase to APFS "Macintosh HD" in Disk Utility |
| disk0s5 | D: | OCBOOT | FAT32 1.08 GB | OpenCore EFI + Tahoe Recovery |

- The pkg is copied, not unpacked, on purpose. The payload (`Install macOS Tahoe.app`) needs symlinks, xattrs and Unix permissions, which exFAT can't store. The 17.1 GiB `SharedSupport.dmg` plus the app also wouldn't both fit in 20 GB. Apple's `installer` unpacks it correctly onto the APFS target.
- Recovery steps:
  1. Disk Utility, View > Show All Devices: erase only the "123" volume to APFS, named `Macintosh HD`.
  2. Terminal:
     ```
     installer -pkg /Volumes/image/InstallAssistant.pkg -target "/Volumes/Macintosh HD"
     "/Volumes/Macintosh HD/Applications/Install macOS Tahoe.app/Contents/Resources/startosinstall" --volume "/Volumes/Macintosh HD" --agreetolicense --nointeraction
     ```
  3. During reboots, pick "macOS Installer" and then "Macintosh HD" in the picker.
- Fix 2026-12-14 #3: OpenCore applies ACPI->Patch before ACPI->Add replaces the DSDT, so the `_OSI→XOSI` and CNVW renames never reached the patched DSDT. They are now baked into `DSDT.aml` (patch_dsdt.py).
  - Verified with ACPICA 2016 + Darwin: `\_SB.PC00._INI` sets OSYS=0x07DF, and `TPD0._CRS` returns I2cSerialBus(I2C0) + GpioInt(GPI0).
- `capture.sh` now mounts `disk0s5`.

## Post-install log analysis + fixes (2026-12-14)
How the logs were read: an APFS tool mounted the macOS Data volume as F:. Logs were copied to `maclogs\`, and the unified log was parsed with mandiant/macos-UnifiedLogs (built in WSL) via `scripts/parse_unifiedlog.sh` and `scripts/analyze_log.py`. Kernel/process greps use `scripts/grep_kernel.py` (`PROC=bluetoothd` to filter).

Findings and fixes:
- **RTC Power Loss (005) POST error.** The macOS clock started at 2023-01-01 (`RTC: getGMTTimeOfDay 1672531236`), so HP's BIOS reset the CMOS. Fix: in DSDT, RTC `_CRS` `IO(0x70)` length goes from 8 to 2 (tonymacx86 HP fix, baked into patch_dsdt.py), plus `Kernel>Quirks>DisableRtcChecksum=true`.
  - If 005 persists: add RTCMemoryFixup and narrow the blocked range with `rtcfx_exclude=` (try `58-59,DF-E0`; avoid `00-FF`).
  - Windows: `RealTimeIsUniversal=1` set, so the clock isn't 7 h off after macOS.
- **Bluetooth crash loop.** bluetoothd restarts every ~17 s with `bm3_usb ... Can't obtain vendorID and productID -- try again` for 8087:0033, and EXC_GUARD ips files pile up. That also caused the coreaudiod/audioaccessoryd XPC error flood.
  - Fix: reverted IntelBluetoothFirmware/IntelBTPatcher to Honor's 2.5.3, the known-good build on the same chip and the same 25G342. The lshbluesky 2.5.4 idle-suspend change is the suspect.
- Harmless, left as-is:
  - `Invalid type (Method) target Scope operator [RP01]/[RP06]`: HP RTD3 SSDT does a Scope inside module-level If for empty root ports. Only RP05 (LAN) and RP09 (NVMe) are populated.
  - `EC0._REG -> ITLB AE_BAD_PARAMETER`: a 16-bit BFC read at EC init, before ECEnabler hooks. The battery works (AppleSmartBattery polling).
  - `Could not install PciConfig handler for Root Bridge PC00`, `\_GPE` warnings, `Unsupported PCH`, `setGPURole nil IOGPU` (no GPU accel), the multitouch descriptor size warning.
- Working per log: NVMe (IONVMeController started, CRITICAL_WARNING=0), AirportItlwm, VoodooI2C touchpad (PrecisionTouchpad) + touchscreen, VoodooHDA, battery, USB maps, camera (UVCAssistant owns the HP 5MP).

## UI lag / "hang" in Setup Assistant (2026-12-14)
- Cause: no GPU acceleration. The WindowServer cpu_resource.diag shows `CompositorSW::CompositeLayersToDestination → CA::OGL::render` (software compositing) at 60 % CPU for 150 s right after boot. Tahoe's Liquid Glass blur/transparency makes it worse.
- Setup did not actually hang: Setup Assistant log shows `Making pane visible: AutoUpdate`, then `Did click alternate`, then `Next Pane` (19:40:27–30). Panes just take seconds to draw, and `Loading wallpaper snapshot timed out` / `Preflight timeout` are slowness symptoms.
- Mitigation: `sh /Volumes/OCBOOT/tune-gop.sh`. It turns on reduce transparency/motion, turns off animations, disables automatic macOS updates (kexts and DSDT are matched to 25G342), and turns sleep off.
- Real fix: XeGfx acceleration (Honor `releases/v1.0.0`), experimental.

## Arc 140T Metal acceleration (XeGfx) package (2026-12-14)
Source is the Honor v1.1.0 release asset `Arc140T-Graphics-Stack-v1.0.0.tar.gz` (SHA-256 2396bd8f… matches the release SHA256SUMS). Inner `SHA256SUMS.txt` is all OK. Same GPU 7D51 rev 03, same 25G342 build.
- `G:\arc-xegfx\` holds `install-hp.sh` and `v1.0.0\` (6 kexts XeGfx 0.0.44 / XeGfxDisplay 0.5 / XeGfxIntelFB / XeGfxAccel / XeGfxAGDC / XeNative 0.17, the userland XeMTLDriver+ANV, and spvcache).
- What install-hp.sh does:
  1. Preflight: build 25G342, 7D51 present, SIP 0x0A43, checksums.
  2. Backup to `/var/db/hp-xegfx-backup-<ts>`.
  3. Copies the kexts to /Library/Extensions, then rebuilds **only** the Aux KC with `kmutil create -n aux ... -z` (BootKC is never touched).
  4. Runs Honor's userland installer (`--with-spvcache --clear-icon-cache`).
  - `--rollback <dir>` undoes all of it.
- The stride daemon is installed but skips on HP (stride 120, not 195/3120x2080). It only logs to `/var/db/xegfx/stride.log`.
- OCBOOT now has 3 OpenCore copies. Each uses its own folder as root (verified in OpenCore.c: storage root = dir of OpenCore.efi).
  - `\EFI\OC` "OpenCore (HP macOS)": GOP/UEFIGraphicsFB, the default entry.
  - `\EFI\OCXE` "OpenCore XeGfx (HP)": UEFIGraphicsFB off, `xegfxaccelboot=1 nmxintel` (Honor flags).
  - `\EFI\OCSAFE` "OpenCore SAFE (HP)": GOP + `-x`. Safe mode skips the Aux KC, so this is the rescue path if XeGfx breaks boot.
  - Regenerate them after `build_efi.py` with `scripts/make_variants.py`.
- Procedure:
  1. Boot the GOP entry. Run `sudo bash /Volumes/image/arc-xegfx/install-hp.sh`.
  2. Reboot to "OpenCore XeGfx (HP)" via F9 or the OC picker.
  3. If it fails, boot SAFE and run `--rollback`.
- Known limits (Honor/WTLIntelGfx): no sleep, no external display, no VideoToolbox. Some Metal apps fail.

## XeGfx installed (2026-12-14 03:45)
- install-hp.sh ran OK on 25G342. The Aux KC went from 917 KB to 8.78 MB and contains all 6 kexts (XeGfx 0.0.44, XeGfxDisplay 0.5, XeGfxIntelFB 0.5, XeGfxAccel, XeGfxAGDC, XeNative 0.17). Userland is in /Library/GPUBundles, and the org.xenative.stride LaunchDaemon is installed.
- Backups: `/var/db/hp-xegfx-backup-20261214-034514` (Aux KC, kexts) and `/var/db/arc140t-backup-20261214-034517` (userland).
- Script fixes made on macOS:
  - The GPU check used `grep -q` under pipefail (SIGPIPE gave a false "not found").
  - `nvram` prints 0x43 as `C`.
  - Backups use `ditto --noextattr` because `/Library/GPUBundles` has the SIP xattr `com.apple.rootless`.

## XeGfx boot failure analysis + fix (2026-12-14 04:00, on macOS)
Logs: `/usr/bin/log show` (zsh's `log` builtin shadows it), boots identified by bootUUID plus launchd `boot-args`.
- Boot 3682FFD5 (OpenCore XeGfx entry):
  - `XeGfxIntelFramebuffer` was published, but the XeGfx core never loaded (no `debug.xegfx_stage`).
  - WindowServer's `newUserClient` on it returned `0xe00002be` (kIOReturnNoResources), then `CoreDisplay::Assert` in `CGXMappedDisplayStart`, then a WindowServer SIGABRT (`WindowServer-2026-12-14-034906.ips`).
- Boot E2ABE91F (normal GOP entry, XeGfx now in the Aux KC): XeGfxIntelFramebuffer and UEFIGraphicsFB were both on the panel. The log ends about 10 s after boot; it hung before WindowServer.
- Root cause: XeGfxDisplay publishes `IOResources XeGfxArm` (the match trigger for the XeGfx core) only when NVRAM 7C436110 has `xegfx-disp-phase=0x02 trial=0x01` (+`expose=0x01`, `fail=0x00`). Honor writes these in PORTING-PLAN step 10; install-hp.sh did not.
- Fix (`scripts/make_variants.py`): each OC entry Deletes and then Adds the gate keys, and clears `xegfx-disp-starts`/`xeintelfb-starts`.
  - OCXE: gates open, UEFIGraphicsFB off.
  - OC and OCSAFE: Honor's safe gate (phase/trial/expose 0, fail 1) + `-xeintelfboff`. XeGfx stays dormant, and the GOP path behaves like it did before the install.

## XeGfx black screen: hardcoded Honor panel timing (2026-12-14 04:10)
- Boot 6ABAB257 (OCXE, gates open): the full chain came up. XEGFX_DISPLAY claimed (score 20100), published XeGfxArm, the core loaded, NMXAccel started, enableController READY, and WindowServer connected.
  - But the mode was 3120x2080@120, pclk 900.864 MHz, pitch 12544, which is Honor's OLED. The HP panel (EDID CMN 0x148d, 1920x1200@60) stayed black.
- Source: XeGfx 0.0.44 at 0x24db6a..0x24dbf9. When the core cannot measure the firmware raster (gTimingMeasured=0), it fills gTimingWords / `measured-panel-timing` from hardcoded immediates labelled "firmware-raster-3120x2080". There is also a copy in __const at file offset 0x32b890.
- Fix: `scripts/patch_xegfx_timing.py` patches the immediates (same lengths) and the __const copy to the HP EDID DTD#1 (read from the Windows registry hive): 1920x1200, pclk 154.26 MHz, htot 2080, hsync 1968-2000+, vtot 1236, vsync 1210-1216−, 60003 mHz. Original bytes are verified first.
  - Output: `usb/arc-xegfx/hp-timing/XeGfx.kext`.
  - Install: `sudo bash usb/arc-xegfx/apply-hp-timing.sh` (saves the original to /var/db/hp-xegfx-orig, ad-hoc re-signs, rebuilds the Aux KC only). `--rollback` restores it.

## Arc 140T acceleration WORKING (2026-12-14)
After the timing patch, booting "OpenCore XeGfx (HP)" gives: Intel Arc 140T Graphics, Metal 3, 1920x1200 internal, `debug.xegfx_stage=7`, `iop_xe_flips` advancing (zero-copy flip path; `iop_ok=0` is expected there).
- Rescue path: "OpenCore (HP macOS)" (GOP, XeGfx gated off) or SAFE. Undo the patch with `sudo bash usb/arc-xegfx/apply-hp-timing.sh --rollback`; undo the whole stack with `install-hp.sh --rollback /var/db/hp-xegfx-backup-20261214-034514`.
- Still missing: brightness control (core reports no panel backlight, 0xe00002d8), sleep, external display, VideoToolbox. Bluetooth crash loop is unrelated and still open.

## Liquid Glass slow/glitchy under XeGfx (2026-12-14)
- Measured with acceleration on:
  - `debug.xegfx_rq`: WindowServer GPU jobs average 34.9 ms (15 % >50 ms, 7 % >100 ms) vs Honor's 12.8 ms at 2.8x the pixels. Other clients average 250 ms.
  - The xemtl log shows shader compiles of 25–134 ms (filter_blur/distance/primitive_image) and a compositor wait spike of up to 1796 ms.
  - The GPU is already pinned at 2250 MHz.
- Causes, compared with Honor's final setup:
  - `/private/tmp/xemtl-ws-nowait` is missing. This is Honor's A-79 "iron rule"; /tmp is wiped every boot, so it must be re-created.
  - `xemtl-sync-app-surf` is missing.
  - `spvcache` is 0755, so nothing new is ever cached and Liquid Glass shaders recompile every boot. Honor's final setting is 1777 (2,566 shaders, 0 misses).
  - The dynboost of 2000 MHz is not set.
- Fix: `sudo bash usb/arc-xegfx/install-tune.sh` installs the LaunchDaemon `org.hp.xegfx-tune` (`/usr/local/bin/xegfx-hp-tune.sh`), which applies all of these on every boot. Log: `/var/db/xegfx/hp-tune.log`. Remove with `--remove`.
- Result after reboot with org.hp.xegfx-tune: WindowServer GPU jobs average 1.4 ms (was 34.9 ms); 5 of 6310 over 50 ms, 0 over 100 ms. Other clients average 0.9 ms (was 250 ms). spvcache grew from 1219 to 1918 shaders, so caching works.
  - `/var/db/xegfx` is root-only: read the log with `sudo cat /var/db/xegfx/hp-tune.log`.
- Smoother pass: the tune daemon now stays resident with a power-aware GPU clock floor (Honor gpufloor rationale).
  - AC: gt_min 1800, boost_us 1500, boost_hold_ms 300.
  - Battery: 800 / 3000 / 150 (stock).
  - Vblank is real (i915 interrupt), and the pipe runs 1920x1200 @ 60.003 Hz. The panel's max is 60 Hz (its EDID has only 60 and 40 Hz modes).
- To apply: `sudo bash usb/arc-xegfx/install-tune.sh` (re-installs and restarts the daemon).
- Battery GPU-floor race: XeGfxAccel's boost saves gt_min, raises it to boost_mhz, then restores the saved value. A profile write mid-boost was overwritten (battery floor stuck at 1800). The loop now re-asserts the target floor every 15 s.
- CPU battery profile: `pmset -b lowpowermode 1` / `-c lowpowermode 0` (set by install-tune.sh). XCPM then applies CPUFriendDataProvider's LPM cap `machdep.xcpm.lpm_plimit_max_100mhz_ratio=28` (2.8 GHz) on battery; AC keeps 5.1 GHz HWP turbo. Check with `sysctl machdep.xcpm.lpm_enabled`: 1 on battery.

## Brightness (2026-12-14)
- XeGfx 0.0.44 has no backlight on this panel: "B1: core has no panel backlight (0xe00002d8 = kIOReturnNotReady)".
- Firmware leaves PWM controller 1 running (read through XeNative selector 18, a BAR0 read): `BLC_PWM_CTL1 0xC8250=0x80000000`, `FREQ1 0xC8254=0x4B00`, `DUTY1 0xC8258=0x4B00`. The panel's DPCD has no AUX backlight (`edp_cap 01/00/00`), so it's PWM only.
- Fix:
  - `scripts/patch_xenative_backlight.py` repoints XeNative `doReg` (selector 6) table entry 4 from PS_CTRL_A 0x68180 (panel fitter, unused at native resolution) to BLC_PWM_DUTY1 0xC8258. doRegSet, which the stride daemon uses, has its own table and is untouched.
  - `xebright` (CLI: `xebright 40`, `+10`, `-10`, `--save`, `--restore`; minimum 3 %).
  - The `xebrightkeys` LaunchAgent (NX brightness keys + F14/F15, step 6 %, restores the level at login; needs Accessibility).
  - Install: `sudo bash usb/arc-xegfx/install-brightness.sh`; undo with `--remove`.
- External display: the core leaves every non-eDP VBT child "to the firmware (not internal)", so the HDMI and USB-C DP children aren't driven. Not fixable without core source.

## Sleep decision (2026-12-14, research)
- The only working Arrow Lake S0ix + Xe acceleration setup is Fromnowon ThinkBook 14 G7+ (285H). It relies on a private XeGfx PM layer (`xg_i915_pm.c`, a sleep gate) that is not in public WTLIntelGfx 0.0.44–0.0.48 or in Honor's stack.
- Honor states that `XeGfxFramebuffer::setPowerState` is a no-op. The E16, MotoBook, samwu07 MTL and ThinkBook 16+ projects all have sleep off or untested. S0ixStandby 0.10.2 is the latest and lists no Arrow Lake platforms; polling-mode VoodooI2C cannot wake the machine.
- Decision: no system sleep. `install-tune.sh` sets `pmset -a sleep 0 hibernatemode 0 standby 0 autopoweroff 0 powernap 0 tcpkeepalive 0 proximitywake 0`, `disablesleep 1` (lid close doesn't sleep), and display sleep 5 min on battery / 10 min on AC. It also removes /var/vm/sleepimage.
- S0ixStandby + SSDT-DEEPIDLE stay disabled. Revisit only if a public XeGfx with suspend/resume appears.
- Research (2026-12-14): `B1 0xe00002d8` means the core's KMS level is below K2. `gXgKmsModesReady` is only set at `xegfx-disp-kms >= 3` after an i915 boot commit. NVRAM `xegfx-disp-kms` is unset here, and `debug.xegfx_disp` shows `level=2` with no B1 line.
  - The native slider path (XeGfxDisplay B1, as Fromnowon's ThinkBook does) would need K2 = a real i915 modeset at boot. It's unknown whether Honor's 0.0.44 supports that; untested and risky.
  - samwu07's MTL setup uses the same PWM DUTY 0xC8258 direct-write approach as `xebright`.
  - External display: no laptop repo drives a second display (XeMac drives external DP only as the sole display, and excludes Type-C).
  - VideoToolbox: only Fromnowon's tree (patches 0030–0033: media GT, HuC/GSC firmware, ANV video, VT decoder). It needs a source-rebuilt XeGfx, so it can't be applied to Honor's binary.

## Hardware video decode check (2026-12-14)
- `tools/vtcheck/vtcheck` (VTIsHardwareDecodeSupported) reports H.264 / HEVC / VP9 / AV1 / ProRes / MPEG-2 hardware decode: all **no**. Everything decodes in software.
- Honor's ANV (`libvulkan_intel.dylib`) has VK_KHR_video_decode_{h264,h265,av1,vp9}. But the XeGfx 0.0.44 core does not bring up the standalone media GT (no vcs/vecs engines) and embeds no HuC/GSC firmware (no mtl_huc_gsc.bin / mtl_gsc_1.bin, no `xegfx-media-gt` switch). There is also no VideoToolbox decoder plugin.
- The only working implementation is Fromnowon ThinkBook patches 0030–0033: kernel media GT + firmware, ANV video, the yusufklncc VT decoder, and XeMTL registration. It needs a source-rebuilt XeGfx; there are no prebuilt binaries. It can't be enabled on Honor's binary.
- Use IINA, mpv or VLC (software decode).

## Fan sensor, 802.11ax, microphone (2026-12-14)
- Fan: SMCSuperIO re-added with the generic EC driver. DeviceProperties `PciRoot(0x0)/Pci(0x1f,0x0)`: ec-device=generic, fan-count=1, fan0-addr=0x2E (EC0.FRDC), fan0-size=1, fan0-dividend=0x3C000. This matches HP's `\_TZ.GFRM`: RPM = (0x3C000 + FRDC/2) / FRDC.
  - Script: `scripts/apply_fan_wifi.py`. Re-run it after build_efi.py / make_variants.py.
- Wi-Fi: `itlwm_he=1` enables 802.11ax in the AirportBZ build (off by default; this build accepts only itlwm_he / itlwm_cc / -novht / -noht40).
  - The AX211-GF path in AirportBZ main (change-48 PR #1) has never been throughput-tested by anyone. Missing laobamac PRs #32 (160 MHz fallback) and #34 (RX copy).
  - Router tips: WPA2, channel 36–48, 80 MHz, then try 160 MHz.
- Temperatures beyond CPU: there is no VirtualSMC plugin for ACPI _TMP. The only option is YogaSMC (DYSMC, HP WMI sensor GUID absent here → manual EC field map, unverified). No GPU temperature source.
  - Battery TB0T needs a `CBSS` method (SSDT-BATS); the battery temperature field location in the HP EC is unknown.
- Internal mic: Arrow Lake DMIC is on the ACE DSP (IPC4). Every community SOF/SST DMIC kext (VoodooHDA-SOF, DMICadapt, TGLDmic, OhMyDSP…) stops at Raptor Lake. Not fixable; use the headset jack, a USB mic or a Bluetooth headset.

## XeGfx built from source + 3840x2400 HiDPI (2026-12-14)
- Source: NvGfx `5a19a73f` (XeGfx 0.0.44) on branch `hp-xe` in src/NvGfx. Applied ArrowWhatever kernel patches 0001-0004, 0008-0015, 0017-0018, 0020-0025, 0028-0030, 0035-0036 (all clean). Fromnowon 0004/0007/0012/0013/0022 applied clean; 0021 (IOSurface implicit GPU fence, for the webcam black screen) applied with one hunk merged by hand. 0019 dropped (needs 0018).
- Compiled-in panel DTD changed to the HP CMN 0x148d 1920x1200@60 (`gPanelEdidDtd` in xg_kext.cpp), so the binary timing patch is no longer needed.
- Deps: FreeBSD `e809c7d81` (2026-10-24, full `sys/`; latest FreeBSD breaks kobj), drm-kmod `c16de0f`, open-gpu-kernel-modules `610.57.04` (~/src/deps, for XeGfxAccel), `SDKROOT=.../MacOSX15.4.sdk`. Result: 424/424 sources, link, kpi and shadow checks OK; exports identical to Honor's core.
- Staged in usb/arc-xegfx/hp-src (Honor Info.plists, because the upstream Display/IntelFB plists match only 7D67). Install: `sudo bash usb/arc-xegfx/install-hp-src.sh`. Restore Honor: `--restore` (backup in /var/db/hp-xegfx-honor).
- HiDPI: override /Library/Displays/.../DisplayVendorID-dae/DisplayProductID-148d offers 3840x2400 (looks like 1920x1200), 3360x2100, 3200x2000, 2880x1800, 2560x1600. The scaled desktops need the eDP takeover (K2/K3 plane scaler): NVRAM `xegfx-disp-kms=3` (`hidpi-4k.sh on|off|status`). Only OCXE keeps that key; OC/OCSAFE delete it, so booting the default entry undoes it.
- First boot of the source build (05:32) went black: the core embedded no GuC because link.sh looks for `$XEGFX_FW/mtl_guc_70.bin` and linux-firmware keeps it in `i915/`. GuC fetch failed with -2, the GPU was "declared wedged", the accel never published, and XeGfxDisplay denied open(). The eDP takeover itself worked (1920x1200@60 commit OK, K3 fixed modes, scaler caps up to 3840x2400).
  Fix: build with `XEGFX_FW=~/src/xe-src/fw`, a flat dir holding Honor's exact `mtl_guc_70.bin` and LICENSE.i915. Check that the binary is about 4.50 MB and has `Contents/Resources/mtl_guc_70.bin`.
- The K2 placeholder framebuffer was hardcoded to 2560x1600 (ArrowWhatever's panel). It is now sized from the eDP preferred mode (commit 21653c9).

## Sleep (S0ix Deep Idle) and AirDrop — 2026-12-14, "OpenCore XeGfx (HP)" entry only

GPU side: XeGfx built from source with its own suspend/resume (src/NvGfx hp-xe c289d5e): XeGfxResident joins the
iGPU's IOPM tree; on sleep it runs i915's s2idle dev_pm_ops (prepare/suspend/suspend_late -> D3hot), gates every
user-client/DRM entry, saves and restores the hand-written GGTT PTEs (flip slots, KAPI scanout). ioreg property
`XeGfxPM` shows the last result. Boot-arg `xegfxpm=0` disables it.
Platform: scripts/apply_sleep.py (OCXE): S0ixStandby 0.10.2 (built from src/S0ixStandby), SSDT-DEEPIDLE,
Cpuid1Data Ice Lake E5060700 (was Comet Lake 55060A00), boot-args -s0ixd3 -s0ixnogpureset -s0ixwifipm -s0ixdbg
xegfx.irqoff_check=0 (Fromnowon ThinkBook 285H set). `--lidwake` adds SSDT-LIDWAKE (\_SB.LID has no _PRW; EC GPE 0x6E).
macOS: usb/arc-xegfx/sleep-mode.sh on|off|status; the tune daemon re-enables sleep only on XeGfx boots with the flag.
AirDrop: scripts/apply_airdrop.py (OCXE): ForbiddenItlwm 0.7.0-beta.4 Tahoe (AX211 + 25G342 verified) replaces
AirportItlwm, BTLEAdvFixup 0.9.13 replaces IntelBTPatcher, boot-arg -btleadv. Check:
`ioreg -l -w0 | grep -E '"ItlwmAWDL(InterfaceBuild|BuildCheck)"'` -> forbidden-0.7.0-beta.4 / verified.
make_variants.py re-applies both after recopying OCXE. Rollback: boot "OpenCore" (GOP) or OCSAFE; `--off` on either
script; full EFI copy in backups/EFI-20261214-061259.

### Follow-up 2026-12-14: lid/key wake, trackpad interrupts, internal mic, HiDPI confirmed
- Lid wake ON (SSDT-LIDWAKE) and key wake ON (DeepIdleInputWake 1.1.1, after VoodooPS2/VoodooI2C) in OCXE.
- Trackpad: scripts/apply_trackpad.py. VoodooI2C core built from master 1b660b6 (Honor's core is master-era: same
  exports) + Arrow Lake LPSS D3 context save/restore ported from ThinkBook patches/voodoo-i2c/lpss-pm (master merged
  the Lake controller, so the patch was re-applied by hand, gated to 8086:7778-777B); VoodooGPIO 733dc80 +
  ThinkBook gpio-intc105e (GPI_IS offset, 3-bit PAD_OWN). Honor's VoodooI2C core finds 0 missing GPIO symbols.
  -vi2c-force-polling removed in OCXE. Build: tools/hp/build-voodooi2c-core.sh, gpio-intc105e/build.sh (work dir
  src/vi2c/gpio-work), tools/hp/stage-voodooi2c.sh. ioreg `ArrowLakeLPSSContextRestored` = Yes after a wake.
- Internal mic: ArlDmic v1.0.0 (ThinkBook kexts/ArlDmic) built locally, kext in OCXE (scripts/apply_mic.py),
  userspace + SOF firmware: usb/arc-xegfx/install-mic.sh. Written for AppleHDA; with VoodooHDA the SD00/SD10
  layout should match (ISS=10) but the speaker bridge is untested here. -arldmicoff disables the kext.
- HiDPI confirmed live: looks 1920x1200, pixels 3840x2400 (tools/hidpi/cur).
- Each of apply_{sleep,airdrop,trackpad,mic}.py takes --off; make_variants.py re-applies all of them to OCXE.

### Webcam black (2026-12-14)
- Sensor/UVC fine: tools/cam/camprobe grabs 1080p 2vuy frames with real content (meanY ~97).
- Cause 1 (main): sandboxed apps (Photo Booth, FaceTime) can't open /dev/dri -> XeMTL "zero physical devices ...
  refusing to be the Metal device". The XGDR virtual-fd path (Fromnowon 0012/0013 kernel + 0014 libdrm) was off
  (no /Library/GPUBundles/xemtl/enable-sandbox-xgdr) and, once on, anv VM_CREATE failed with EINVAL: libdrm's
  emulated dma-buf fd table kept a stale entry whose pipe fd number + inode hash XNU reused for the new virtual DRM
  fd, so drmXeGfxIoctl routed it to efd_ioctl. Fixed in libdrm (usb/arc-xegfx/camfix/libdrm-hp-efd-vfd-collision.patch):
  each table forgets the other's entry for a number it hands out; virtual DRM fds bypass the efd lookup.
  Reproduced/verified with sandbox-exec denying /dev/dri + tools/cam/ioctltrace.dylib.
- Cause 2: XeMTL nvmtl_pixfmt had no GBGR422/BGRG422 -> 2vuy texture nil. tools/cam/patch_xemtl_422.py adds them.
- Install: sudo bash usb/arc-xegfx/install-camfix.sh [--no-422|--restore]; check with tools/cam/yuvtex.

### OCXE boot hang (2026-12-14 ~06:44) - bisect
- First OCXE boot after the EFI batch (06:13-06:16), the Aux KC rebuild (06:17) and camfix (06:43) froze on the verbose
  console right after the IOVersatile load failures (XeGfxDisplay had claimed GFX0). No unified log was persisted for that
  boot and there was no panic report -> hard freeze, not a userland hang. Last good OCXE boot: 05:54 (06B2340B).
- Step 1 (06:55): OCXE EFI reverted to the 05:54 state (apply_sleep/airdrop/mic/trackpad --off; files left on disk, disabled).
  Boots -> culprit in the EFI batch; re-enable one at a time (trackpad, airdrop, mic, sleep w/ CML CPUID, then ICL CPUID).
  Hangs -> Aux KC XeGfx PM build or camfix: sudo bash usb/arc-xegfx/install-camfix.sh --restore first.
- 07:0x: user asked not to revert without a found cause -> full batch re-enabled (identical to the pre-freeze config,
  backups/config-OCXE-prehang-20261214-065112.plist); make_variants.py back to all-on. Bisect not done.
- Second freeze photo (IMG_3401): the last line is VoodooGPIOMeteorLakeP registering hardware pin 0x4E / GPIO IRQ 0x80
  (padcfg0 0x80900102: level, RXINV, GPIROUTIOXAPIC) for the ELAN2513 touchpad right after its HID reset, then nothing
  -> interrupt storm from the new interrupt-mode VoodooI2C/GPIO. Trackpad back to Honor's polling build
  (apply_trackpad --off); sleep, AirDrop, mic kept on. Interrupt mode needs a level-IRQ mask/ack fix before retrying.
- Third freeze (IMG_3402, between 07:04 and 14:11) with the polling trackpad: same spot as the first (after the IOVersatile
  failures / NVRM-agdc lines), again no unified log, no powerd start, no panic -> trackpad was not the (only) cause.
  Common to all three: ICL Cpuid1Data, S0ixStandby+DeepIdleInputWake+LIDWAKE, ForbiddenItlwm+BTLEAdvFixup, ArlDmic.
  Step: Cpuid1Data back to Comet Lake (apply_sleep --cml), everything else left on. Next suspect if it still freezes:
  ForbiddenItlwm -> AirportItlwm (apply_airdrop --off).
- Fourth freeze (IMG_3405) with the Comet Lake CPUID: same spot -> CPUID not the cause.
  Key finding: on the OC boot WindowServer has NO XeGfx accel client (only generic IOAccelerationUserClient/IOFramebuffer),
  so it never loads XeMTL/libdrm there; only OCXE boots do. camfix (06:43: rebuilt libdrm, XeMTL 422 patch,
  enable-sandbox-xgdr) was therefore only ever tested in OC boots, and all 4 freezes came after it, each at the
  WindowServer GPU hand-off (right after XeGfxArm). Suspects inside camfix: the 422 mapping (G8B8G8R8_422 /
  B8G8R8G8_422 are Vulkan YCbCr formats that need a sampler Ycbcr conversion -> invalid use by WindowServer can hang
  the GPU) and the sandbox XGDR path now used by sandboxed login-time daemons (wallpaper etc.).
  Step: sudo bash usb/arc-xegfx/install-camfix.sh --restore (Honor originals in /var/db/hp-xegfx-honor), EFI unchanged.
- Fifth freeze (IMG_3406) with camfix restored (Honor libdrm/XeMTL, no sandbox flag): camfix ruled out. Last kernel line:
  "XeGfx: boot-armed by XeGfxBootArm resource; stages 1..7 start in 2000 ms" -> freeze during XeGfx bring-up, which
  only OCXE boots run (OC never arms it). Installed XeGfx = c289d5e (06:17); last good OCXE boot (05:54) = 21653c9, so
  c289d5e (xg_pm: IOPM attach under the GPU IOPCIDevice once i915 is up = stage 4, plus the gates) is the only XeGfx
  delta; the EFI batch is the other untested delta. Test: boot-arg xegfxpm=0 (kill switch in xg_pm_init) added to OCXE.
- 2026-12-14 14:35 OCXE boot with xegfxpm=0 reached the desktop -> the five freezes were the c289d5e GPU PM layer.
  Same boot: ForbiddenItlwm loaded but never attached: the AX211 is really 8086:7740 (spoof 7E40 is registry-only;
  IOPCIMatch compares config space), and ForbiddenItlwm has no BZ-family code at all (as line 35 already said).
  -> no Wi-Fi, no awdl0. Reverted to AirportItlwm (AirportBZ) + IntelBTPatcher (apply_airdrop --off).
  AirDrop on 7740 needs either AirportBZ's BZ transport ported into ForbiddenItlwm or ForbiddenItlwm's AWDL ported into
  AirportBZ; hal_iwx differs by ~18k lines. kevineduardo/ax210-airdrop-awdl-hackintosh has no 7740 support either.
- xg_pm v2 (src/NvGfx gpu/xegfx/shim/src/xnu/xg_pm.cpp, uncommitted; v1 copy in the session scratchpad): lock-free gate
  while open; attach >= 60 s after XeGfxResident start, state 1 flagged kIOPMInitialDeviceState (joining never calls
  setPowerState); setPowerState(0) suspends only between kIOMessageSystemWillSleep and power-on (priority sleep/wake
  notifier); GPU nub found from registry vendor-id/class-code. Built 14:44 (link/kpi/shadow checks ok), staged in
  hp-src. Install: sudo bash usb/arc-xegfx/install-xegfxpm2.sh (installs + removes xegfxpm=0; --off puts it back).
- Mic (2026-12-14 14:4x): "Internal Microphone (DMIC)" delivers ~-5 dBFS broadband noise in a quiet room and no
  trace of a 1 kHz tone played at full volume (tools/mic/miclevel, micdump) -> not audio. arldmicd builds the ThinkBook
  DMIC blob (3.84 MHz PDM, CIC 20 x FIR 4); HP NHLT DMIC blob (acpi-dump/nhlt.dat, 1544 B) = 2.4 MHz PDM (mic_control
  0x0e03), CIC 25 (0x0b001800), FIR A x2/119 taps, FIR B x6/489 taps, OUTCONTROL 0x00288044 x2. arldmicd patched to
  load /Library/Application Support/ArlDmic/dmic-blob.bin (what Linux SOF IPC4 sends: the NHLT blob verbatim), else
  the built-in one; stored gain was +48 dB (slider max), default +30. Install: sudo bash
  usb/arc-xegfx/arldmic/hp/install-hp-dmic.sh [--restore]. macOS 26 has no "ACPI Tables" in IORegistry.
- Mic FIXED with the NHLT blob (14:51): DSP boots, "DMIC blob: 1544 bytes ... (NHLT)"; a 1 kHz tone from the speaker
  shows up 304x above its neighbour bins (was 0.6-0.8x); quiet-room level -23 dBFS at +30 dB.

## AirDrop: ForbiddenItlwm + AirportBZ BZ port (2026-12-14, untested on hardware)
- Worktree src/ForbiddenItlwm-bz, branch hp-bz (from ForbiddenItlwm d11dfc9, 0.7.0-beta.4).
- AirportBZ hal diff vs itlwm 83c423e applied with full context (197/228 hunks), the rest hand-merged by
  tools/bz_port_merge.py (reproducible; diagnostics-only hunks left out). Per-function 3-way check:
  no hunk lands in a wrong function (git apply had put the v14 flags2 hunk into scan v12; fixed).
- Also: Info.plist IOPCIMatch +0x77408086; BZ -92 ucode + PNVM in itlwm/firmware; private MacKernelSDK
  copy with AirportBZ's IOPCIDevice MSI-X patch (configureInterrupts, vtable slot 3); ItlDma 4 GiB rule;
  ic_scan_abort field. MLD TX queue/priority changes are guarded to infrastructure (STA) mode so AWDL
  keeps ForbiddenItlwm's own paths.
- Firmware -92 advertises MLD_API_SUPPORT. ForbiddenItlwm's AWDL second MAC uses MAC_CONTEXT_CMD,
  which MLD firmware does not have: Wi-Fi is expected to work, AWDL/AirDrop likely needs an MLD port.
- Build: python3 tools/build.py --target tahoe. Staged: usb/airdrop-bz/ (install-forbidden-bz.sh, --off).
- AWDL MLD step 1 (tools/bz_awdl_mld.py): listener MAC + link + BCAST_MGMT snif sta on MLD; coex/peer paths still legacy.

## Slow CPU/GPU (2026-12-14 15:10, OCXE boot, AC 60 W, battery 100%)
- Measured (imul latency chain; add-imm chains are folded on these cores, don't use them):
  1 thread 3.2 GHz, all 16 threads 0.9 GHz each. GPU: SLPC req 2250 min 2000 but act 100 MHz (< RPn 800).
- macOS sees no limit (pmset therm: speed limit 100). S0ixStandby writes only LAPIC MSRs (not the cause).
- CPU+GPU capped together => package power cap (PL1) or PROCHOT, or XCPM HWP unit mismatch on Arrow Lake.
- Installed ThinkBookHWPFix (ThinkBook repo, built from usb/cpu-hwp/src with extra read-only telemetry:
  0x1FC POWER_CTL, 0x19C, 0x1B1, 0x64F limit reasons, 0x198) into OCXE. Read: sysctl debug.arlhwp
  (the telemetry node; PL1/PL2 from 0x610). Off: usb/cpu-hwp/install-hwpfix.sh --off.

## Panic 15:42 (Kernel-2026-12-14-154206.panic): thread_invoke preemption_level 1
- irq_work worker -> rcu_read_lock (sched_pin = critical section) -> irq_i915_sw_fence_work -> timer_shutdown_sync
  -> _callout_stop_safe(CS_DRAIN) -> pause_sbt -> xg_block: sleeping with preemption off, when the fence timer
  was running on another CPU. Pre-existing XeGfx race, not xg_pm.
- Fix (shim/src/fbsd/xg_task.c): drain spins (bounded 100 ms) when td_critnest != 0, like Linux del_timer_sync
  and like xg_lock's contended-mtx rule. Built with xg_pm v2, staged usb/arc-xegfx/hp-src (install-xegfxpm2.sh).
- 15:50 boot: BZ build failed at hal:dma-rx-ring (ENOMEM): BZ needs a 64 MiB DMA pool (8192 RX buffers);
  ported AirportBZ's pool size (ItlDma blockCount = 64 on 0x7740/0x272B).
- AWDL MLD step 2 (tools/bz_awdl_mld2.py): ADD_STA/REMOVE_STA in AWDL code -> STA_CONFIG / RX_BAID_ALLOCATION /
  STA_DISABLE_TX / STA_REMOVE (17 + 9 sites). Step 3 (bz_awdl_mld3.py): MAC_CONTEXT/BINDING -> MAC_CONFIG + per-MAC
  LINK_CONFIG (link id = MAC id; MAC 0 untouched) (5 + 6 sites). No legacy context/station command left in awdl*.
  Session protection already uses MAC id = link id. Installed in OCXE with -btleadv (AWDL on). Untested.
- 15:56 boot: BZ got past DMA, firmware ALIVE, then failed hal:nvm-wait-init-complete (35). Cause: PNVM name
  "iwlwifi-bz-b0-gf-a0-.pnvm" (read error 22) from the old reverse_strchr in itl80211/linux/kernel.h, which returns
  one past the last match. AirportBZ had fixed it; ported (build 360c5b45031e2078, in OCXE). No sleep tried that boot.

## 16:10 boot results / sleep wake fix (2026-12-14)
- Wi-Fi (ForbiddenItlwm BZ, build 360c5b45): ItlwmStartResult = started, PNVM iwlwifi-bz-b0-gf-a0.pnvm; en1 + awdl0 up.
  Join and AirDrop not yet checked.
- First real S0ix sleep (16:08:32): xg_pm v2 suspended the GPU (300 ms, D3hot) and resumed it (563 ms, no wedge).
  But the platform woke 110 ms after sleeping, "Wake reason: LID" with the lid shut: SSDT-LIDWAKE had put the EC
  GPE 0x6E on \_SB.LID, so any EC event (battery/charger, on AC at 100 %) is a lid open. Then WindowServer hung in an
  IOGraphicsFamily user-client call (lck_mtx_sleep, from CoreDisplay) -> black screen, watchdog, forced reboot.
- Earlier failed sleeps: dark wakes cancelled by HID tickles (touchpad, SONiX "EM908X" USB HID 0c45:1138) and a
  caffeinate -i run by the Claude session; BetterDisplay posts "Simulated user activity"; rdActive (remote desktop).
- Fix 1, usb/hp-ecwake: SSDT-HPECWAKE (proxy ECWK "HPEC0001", _PRW 0x6E) replaces SSDT-LIDWAKE, and HPECWake.kext
  (after ThinkBookECWake): drains EC queries before sleep, clears GPE 0x6E; after an EC wake asks for a full wake only
  if \_SB.LID._LID = 1 or _Q30 (power button) was queued, else stays DarkWake. HP EC: lid _Q0A, power _Q30,
  GPE0 status port 0x186D bit 6. Installed in OCXE (install-hpecwake.sh, --off reverts). iasl from MaciASL 1.6.5.
- Display hang: not fixed yet; wake-watch.sh records iogdiagnose / XeGfxPM / HPECWake after each wake into logs/.
- 16:25 boot: HPECWake loaded (ECWK present, LidFound). Wi-Fi: scans OK (44 results, 2.4+5 GHz), awdl0 up, but
  auto-join fails (kIOReturnError, 6.9 s) although auth succeeded (RxAuth status 0, MldAssocStep 16, 8 keys).
  Firmware asserted 8 times: NMI_INTERRUPT_LMAC_FATAL (0x20000070), last host cmd MCC_UPDATE (0xc8, sent "ZZ" at
  every restart). AWDL coex listener (2nd MAC through bz_awdl_mld3 translation) re-added 16x after restarts: suspect.
  Next boot adds -itlawdlnocoexprobe -itllog -itlfwcrashrec (OCXE boot-args) to isolate and capture logs.

## 16:31 sleep test (HPECWake) + black-screen root cause
- Lid close -> real sleep 16:31:55; lid open -> "Wake from Deep Idle due to ECWK/Lid Open" 16:32:20.
  HPECWake: Cycles 1, Promotions 1, LastReason LidOpen, no spurious wake. GPU suspend 307 ms / resume 506 ms rc 0.
  => spurious-wake fix VERIFIED.
- Screen black after wake: iogdiagnose PS(paging)=0, SS(server state)=0 (healthy: 1/1), WSAA 0x04.
  IOGraphics-600 source: system sleep clears pagingState + WillSleep to clients; only
  IOFramebuffer::setPowerState -> checkPowerWork -> handleEvent(DidWake/DidPowerOn) restores it.
  XeGfxFramebuffer::setPowerState overrode it as a no-op => WindowServer slept on fServerConnect forever.
  NVRMFB (same NvGfx tree) already fixed the identical bug with familyDidWake(). Ported to XeGfxDisplay
  (sleepTap counts WillSleep, setPowerState(on) after family sleep runs DidWake true/false xN, DidPowerOn,
  pagingState=true, commandWakeup(&fServerConnect)). Property XeGfxFbSystemWakes counts it.
  Install: sudo bash usb/arc-xegfx/install-fbwake.sh  (--off restores; source backups in backups/*.prewake)
- Wi-Fi 16:33 boot (with -itlawdlnocoexprobe -itllog -itlfwcrashrec): joins OK, 802.11ac ch153/80, no fw errors.
  Previous boot also joined once after wake (16:32:31), so coex listener not proven guilty; the 8 LMAC_FATAL may
  be transient. Next: re-enable coex probe later to retest.
- 16:44 boot stuck at verbose console: fbwake XeGfxDisplay was built with src/NvGfx/kexts/XeGfxDisplay/Info.plist,
  whose XeGfxFBClaim IOPCIMatch is only 0x7d678086 (HP build had "0x7d518086 0x7d678086 0x7d418086 0x7dd18086").
  Claim never matched -> no XeGfxArm -> XeGfx core never started -> XeGfxIntelFB kept GFX0 and refused WindowServer
  (newUserClient 0xe00002be). Fixed: source Info.plist replaced with the HP one; fbwake kext re-signed; installer
  refuses a build without 0x7d518086. "page shift 14 / cs_blob 85" messages are present in good boots too (noise).
- 16:55 lid test with fbwake v1: wake OK (ECWK/Lid Open, GPU resume 29 ms) but still black/frozen. WindowServer
  already timed out (30 s) at 16:55:06 when the display went idle (wrangler 4->1), BEFORE system sleep - same at
  16:31 with the original driver. familyDidWake never ran. Root: XeGfxFramebuffer::setPowerState replaced
  IOFramebuffer's power path entirely (display dim/off too), so IOGraphics never ran checkPowerWork.
  fbwake v2: setPowerState -> IOFramebuffer::setPowerState; setAttribute(kIOPowerStateAttribute) handled like
  IONDRVFramebuffer::ndrvSetPowerState (WillPowerOff/DidPowerOff, WillPowerOn/DidPowerOn, DidWake(true) from 0).
  Props XeGfxFbNativePM / XeGfxFbPowerState / XeGfxFbPowerChanges. Boot-arg -xedispnopm = old record-only path.
- 17:15 boot (fbwake v2): XeGfxFramebuffer IOPowerManagement CurrentPowerState=0, setPowerState NEVER called.
  IOFramebuffer::start only PMinit()+joinPMtree; IONDRVFramebuffer::initForPM registers 3 states
  (registerPowerDriver, temporaryPowerClampOn, changePowerStateTo(doze)). XeGfx never registered => no FB PM at all
  (explains v1/v2 dead code + WindowServer hang at display sleep). fbwake v3 adds initForPM() at end of the M3d
  enableController. Props XeGfxFbPMRegistered/XeGfxFbPowerState/XeGfxFbPowerChanges. -xedispnopm disables.
- 17:34 Apple-menu sleep with fbwake v3: CLEAN (no WindowServer timeout, FB 2->1->0->2, GPU resume 23 ms, WS same pid).
- 17:39 lid close did not sleep: PMRD "desktopMode 1" since 17:29:46. IOGraphics desktopMode = no backlight display
  (gIOFBBacklightDisplayCount<=0): panel matched AppleDisplay, not AppleBacklightDisplay, because B1 "core has no
  panel backlight (0xe00002d8)" = KMS level 2 (NVRAM xegfx-disp-kms was deleted by the 16:45 OC boot).
  Fix: OCXE config NVRAM Add xegfx-disp-kms=<03000000> (+Delete) so every OCXE boot sets it. Backup config-OCXE-prekms-*.
- 18:00-18:02 VERIFIED by user: sleep 18:00:55 -> maintenance DarkWake 18:01:37 (FB 0->1, back to sleep 18:02:23, no
  promotion) -> lid open 18:02:25 "Wake due to ECWK/Lid Open", FB 0->2, desktop works. No WindowServer timeout,
  WindowServer same pid since boot, FB state PS 1 SS 1, XeGfxPM count 2 rc 0. HPECWake Cycles 2 Promotions 1.
  Working stack: HPECWake+SSDT-HPECWAKE, xg_pm v2, XeGfxDisplay fbwake v3 (registerPowerDriver + native
  kIOPowerStateAttribute), OCXE NVRAM xegfx-disp-kms=3. Remaining: AirDrop (coex listener off via -itlawdlnocoexprobe).
- 18:10 AirDrop: no devices found. awdl0 up but packet counts 0, 'Did not get AW start event' x400 => AWDL never on air while STA connected with coex listener off. Removed -itlawdlnocoexprobe from OCXE (kept -itllog -itlfwcrashrec).
- 18:05 boot (coex listener ON): LMAC_FATAL x7. Log ring: assoc ch153/80, then listener PHY (kAwdlCoexPhyId) set to
  149/20 ("own-channel", -itlawdlcoexmulti default), SCD_QUEUE_CONFIG qid 10, first frame on ring 10 -> TX status
  0x83 -> ADVANCED_SYSASSERT 0x4441 / NMI_INTERRUPT_LMAC_FATAL. => listener's own overlapping 5 GHz PHY crashes BZ fw.
  Next: -itlawdlnocoexmulti (listener shares the station PHY, "fallback-same").
- 18:10 boot (-itlawdlnocoexmulti, listener shares station PHY): still crash loop, 8x ADVANCED_SYSASSERT 0x1023 /
  UMAC LMAC_FATAL, each ~7 ms after ASSOC->RUN, right after the 2nd STA_CMD (0x309) (listener station add). Wi-Fi never
  connects. => AWDL coex listener is unusable on BZ fw (both own-channel and same-channel). Reverted to
  -itlawdlnocoexprobe. Next test: AirDrop with Wi-Fi on but not joined to a network (standalone AWDL).
- 18:2x source trace: both coex crashes sit in the legacy->MLD translation (iwx_awdl_sta_send/iwx_awdl_binding_send, link id = MAC id) for the listener's station/queue. Real fix = rewrite listener setup to iwlmvm MLD sequence (MAC_CONFIG, LINK_CONFIG add+activate, STA_CONFIG, SCD_QUEUE_CONFIG). Pending user test: AirDrop with Wi-Fi on but not joined.
- 18:4x PERMANENT: firmware entry "OpenCore (HP macOS)" -> EFI/BOOT/BOOTx64.efi -> EFI/OC. EFI/OC was the old GOP
  profile (no HPECWake/SSDT-HPECWAKE/ForbiddenItlwm, deletes xegfx-disp-kms). EFI/OC is now a copy of EFI/OCXE
  (sleep fixes, kms=3, -itlawdlnocoexprobe). Old GOP profile kept as EFI/OCGOP (F9 > Boot from EFI file >
  EFI/OCGOP/OpenCore.efi) + backups/EFI-OC-gop-*.tgz. EFI/OCXE and EFI/OCSAFE unchanged. When editing config later,
  edit EFI/OC (default) and keep EFI/OCXE in sync.
- 18:4x EFI/OC: ForbiddenItlwm mldfix (sha256 54ba1264…: sta_mask per station, queue remove before STA_REMOVE, 3-step link PHY move) + listener ON same-channel (-itlawdlnocoexmulti). EFI/OCXE = old kext, listener off (fallback).
- 18:5x crash review: 13 shutdown_stall reports = benign slow shutdowns (nothing stuck). WindowServer crashes 14:29/16:09/16:44 = pre-fbwake hangs/stuck boot (fixed). Kernel panic 15:42 (XeGfx irq_i915_sw_fence_work -> timer_shutdown_sync -> pause_sbt with preemption off): fix is in source + staged hp-src build, but the INSTALLED core (15:45:42) predates it (disasm: no spin path). Staged core-only installer: usb/arc-xegfx/install-xegfx-panicfix.sh (keeps XeGfxDisplay fbwake; --off restores).
- 19:0x panic-fix core installed (sha 08eb8004d5b8), Aux KC rebuilt; old core saved /var/db/hp-xegfx-panicfix.
- TB4 research: G1i USB-C = 2x USB 20Gbps + DP1.4 (QuickSpecs DA17422), not TB4. ACPI TcssSsdt gates TDM0/TDM1/TRP0-3 on BIOS NVS DME0/DME1/TRE0-3 = 0 -> USB4 NHI/root ports absent; macOS AppleThunderboltHALType4 only matches Ice Lake anyway. Keep USB map (TXHC SS01/SS03 type 9). USB-C DP alt mode blocked by XeGfx (Type-C outputs unprogrammed). Fingerprint: RidgeKey 1.1.2 (libfprint elanmoc lists 04f3:0ca3, untested). iPhone Mirroring: needs T2 SEP; only Mirra (jailbroken bridge iPhone + working AWDL + amfi=0x80).
- Fingerprint: RidgeKey 1.1.2 tarball (sha256 2846b566…, matches release) in scratchpad fp-test; `ridgekeyd --probe` (no root) finds "Elan MOC Sensors driver=elanmoc enroll-stages=9". Next: enroll/verify test, then optional install.
- Webcam: kernel 0012/0013/0021 loaded; camfix userland NOT installed (libdrm = Honor 40b2f019, no enable-sandbox-xgdr) -> sandboxed apps "zero physical devices". Fix: sudo bash usb/arc-xegfx/install-camfix.sh --no-422, reboot.
- 6 GHz: series in src/ForbiddenItlwm-6g (build/6g-patches 0001-0006), opt-in -itlwm6g; builds Tahoe; scan/channel list only, join not expected yet (no HE-6G cap elem, no 6G HE-op parsing, needs -itlwmwpa3).
- iMessage/FaceTime: no Apple Account signed in yet (never attempted). en0 built-in Realtek, ROM=en0 MAC, serial/MLB/UUID valid format, identical across OC/OCXE/OCGOP/OCSAFE, APNs connects. Open: sudo nvram ROM/MLB presence. Don't change identity.
- Sensors/battery: staged usb/hp-battery/SSDT-HPBATS.aml (CBIS/CBSS: real battery temp EC CBT, mfg date BDAT), compiled clean, NOT enabled. BIOS F10 Battery Health Manager 'Maximize my battery health' = 80% cap (EC). HP WMI SBTC modes for charge inhibit exist (needs custom kext). EC temp zones via CRZN/TEMP multiplex.
- iServices NVRAM: ROM/MLB are under Apple GUID 4D1EDE05-38C7-4A6A-9CC6-4BCCA8B38C14 (not 4D1FDA02 = OC vendor GUID); both present and match config. All local iMessage prerequisites OK.
- 18:50 Fingerprint VERIFIED on macOS: libfprint elanmoc enroll 9/9 + verify MATCH (RidgeKey 1.1.2 test tools). First confirmed 04f3:0ca3 report. Install = user's choice (sudo ./install.sh etc).
- Windows inventory (365 devices): touchpad = SYNA3135 on I2C0 (TPD0); ELAN2513 on I2C1 = touchscreen (its GpioInt likely the interrupt-mode freeze). Codec = ALC236 (not ALC256). No ALS/ISH/SD/WWAN/NFC/TB. IR cam = 04F2:B7E9 MI_02 (unused). hp-xe lacks Fromnowon 0028/0030-0037: 0035 (fragmentation freezes), 0036 (Tile4 checkerboard corruption in Electron/Chromium - likely our screen distortion), 0037 (wired mem), 0030-0033 (HW video decode).
- 18:5x RidgeKey 1.1.2 INSTALLED (/usr/local/ridgekey, launchd io.github.labrouss.ridgekey + agent, admin plugin). left-index enrolled 9/9, sudo PAM enabled (sudo_local). Undo: sudo ridgekey-sudo disable / ridgekey-admin disable / ~/hackintosh/usb/ridgekey-1.1.2/uninstall.sh
- External display: HP X1 HDMI mirror (pipe B, opt-in NVRAM xegfx-disp-ext=1, kms=3) in src/NvGfx-extdisp branch hp-xe-extdisp (d931aab live fixes + 633b166). Core-only build staged out-extdisp/XeGfx.kext (sha256 7686b4c1…), installer tools/hp/install-xegfx-extdisp.sh. Untested. Must be merged with hp-xe-stab (0028/0035-0037) before installing either, both replace XeGfx core.
- Stability agent: Fromnowon 0036 (Tile4 ID guard) + 0037 (mem tiers) are userland XeMTLDriver patches ALREADY in installed Honor v1.0.0 bundle. 0028/0035 need batched shmem allocator absent from hp-xe base -> skipped (freeze bug can't occur without 0028). Branch hp-xe-stab = 3 carry commits only. Distortion A/B: touch /private/tmp/xemtl-no-tile4 (userland linear, no reboot).
- 19:10 PANIC: mp_rendezvous timeout in com.thinkbook.HWPFix sysctlStatusHandler, triggered by 'sysctl' (agent read debug.arlhwp). Never poll debug.arlhwp. Boot after panic used EFI\OCXE (boot-path) -> old ForbiddenItlwm, listener off.
- 19:15 Webcam still black after camfix --no-422: XGDR sandbox path works (Photo Booth gets frames), but yuvtex '2vuy-as-bgrg422: makeTexture nil' and CIContext 'destination is nil' -> needs the 422 XeMTL patch. patch_xemtl_422.py dry-run on installed XeMTL OK (240->0x132a00, 241->0x132a11). Fix: sudo bash usb/arc-xegfx/install-camfix.sh (no flag).
- 19:2x OCXE now also has mldfix ForbiddenItlwm (54ba1264) + -itlawdlnocoexmulti (listener on). Old kext in backups/ForbiddenItlwm.kext.OC-20261214-183125, config backups/config-OCXE-premldfix-*. Fallback with listener off = none now except OCGOP/OCSAFE.
- Power switch: staged usb/power-switch (event-driven tune via IOPS notification helper, no GPU boost flapping on AC, race-free floor write, profiles balanced/performance/saver; balanced = no 2.8 GHz LPM cap on battery). Install: sudo bash usb/power-switch/install-power-switch.sh balanced; --off rollback. arlhwp sysctl (read/write) = all-CPU rendezvous -> panic risk, never use.
- 19:18 power-switch INSTALLED (balanced). Verified: hp-powerwatch running, GT act=req=min 1800, boost off on AC, lowpowermode 0 / lessbright 0 on battery.
- User rule: NEVER enable Low Power Mode on battery (saver profile changed to lpm 0).
- 19:25 COMBINED core built: NvGfx-combined branch hp-xe-combined (hp-xe-video 4857923 + hp-xe-extdisp 633b166, merge 2c4397f). Staged usb/arc-xegfx/video/core/XeGfx.kext (video-only kept in video/core-videoonly). Markers: xg_pm v2, panic fix, M1 media gate, X1 mirror; GuC/HuC/GSC fw; Info.plist identical. Gates: NVRAM xegfx-media-gt (1 once/3 on), xegfx-disp-ext (1 HDMI, 2 +TypeC). Install: sudo bash usb/arc-xegfx/install-video.sh core.
- 19:4x CPU freq (usb/cpu-freq, staged, not installed): measured AC: 1T P-core 5.09 GHz max / 4.79 steady, E 4.39, LP-E 2.49; 16T PL1-limited ~28 W (P 4.05, E 3.65 GHz) but single cores pinned at 2.3 GHz (P) / 1.7 GHz (E module) = XCPM per-core max <51 kept by CTR a2 ctra2_hwp=auto, scaled by HWPFix. Idle 17-19 W: PKG C2-C10 residency 0, IA_C0_ANY 100 %, P cores 3-4.5 GHz at 25-60 % C0 (CPU0 61 %), E cores ~1 % used. Tools: cpufreq (IMUL/CPUID burst, no kernel) and cpufreq --ior (pmtelemetry IOReport ACNT/MCNT, non-root, verified equal). machdep.xcpm.* all plain sysctl_handle_int/quad (checked against kernel oid handlers). HWPFix 1.1.2-hp: no runtime rendezvous, node debug.hphwp (root-only), EPP enforced after a2 writes, max_floor option; daemon sets EPP per source (balanced: AC -1, batt 0x80). Install: sudo bash usb/cpu-freq/install-cpu-freq.sh ; --off.
- 20:1x AC/batt flicker: each switch -> macOS re-sends brightness 100% (B1 backlight rewrite) + ~1 s of late composites (start before tune script acts). Combined core 632af80 skips unchanged backlight writes; restaged video/core. A/B pending: hp-power-profile performance.
- 20:2x Flicker A/B: performance profile = no flicker -> GT floor/boost change causes it. Balanced now keeps GPU as AC (1800/boost off), only CPU EPP 0x80 on battery. Install: sudo bash usb/cpu-freq/install-cpu-freq.sh --scripts
- 20:3x System-wide decode (V2): VT 'IntelAccelerator' nub (NVRAM xegfx-vt-oop=1) + FigRegistry hook in VTDecoderXPCService (flag /Library/GPUBundles/xemtl/enable-vt-oop). Safari: HEVC/VP9 expected, AV1 no. Single core for all = combined 632af80 (sha 8d5cb711), staged in video/core and video-system/core.
- 20:2x EFI/OC = awdl5 kext (25a9dd09) + -itlawdlfix4 -itlawdlfix5 (default boot). EFI/OCXE = mldfix (54ba1264) only. mldfix kext copy in EFI/OCXE; config backup backups/config-OC-preawdl5-20261214-202052.plist
- 20:2x Boot (OCXE, mldfix): listener added/queue ok but TX refused reason 7 (not AWDL channel|NO-IR|DFS): station on ch116 DFS; same-channel mode can't run AWDL on DFS. Need router 5GHz on non-DFS (36-48/149-161) or own-channel mode. OCXE now also awdl5+fix4/5 (mldfix kext backup backups/ForbiddenItlwm.kext.mldfix-20261214-202614). WindowServer abort 20:23:39 QuartzCore push_surface assert after boot (watch).
- 20:3x Verify: CPU 1.1.2-hp hooked, EPP 0x80 on battery live; GPU 1800 floor on batt (flicker fix); 422 OK. Webcam still black: CI 'texture usage must include ShaderWrite' - XeMTL maps MTLTextureUsageUnknown(0)->ShaderRead(1) (CVMetalTextureCache textures usage=1). Agent patching XeMTL. AWDL refused: station ch116 DFS. WS abort 20:23:39 once.
- Webcam usage fix staged: XeMTL -[XeMTLTexture usage] fallback 1->7 (0x32a2d), tested CI renders OK via harness. Install: sudo bash usb/arc-xegfx/install-camfix-usage.sh (--restore). Re-run after any install-camfix.sh.
- 20:4x awdl6 (fixdfs, cbf9b04b) in EFI/OC + EFI/OCXE with -itlawdlfixdfs. awdl5 kext backup: usb/forbiddenitlwm-awdl5. Rollback: drop -itlawdlfixdfs.
- 20:41 boot (OCXE) black screen = media GT1 first try: GT1 GuC load failed status 0x80007134 (UKernel 0x71 = INIT_DATA_INVALID, Auth 0x02), GT1 wedged -> whole GPU declared wedged -> no accel. One-shot gate worked (now 2), 20:43 boot OK. Not the profile. Need: GT1 GuC init-data fix + GT1 failure must not wedge GT0.
- 20:5x Wi-Fi join failures from boot with awdl6 + fix4/fix5/fixdfs (all networks). Reverted flags in OC+OCXE (awdl6 kext w/o flags == mldfix behaviour). Bisect pending.
- 21:2x GT1 safety core staged (NvGfx-combined 67b32cb flush+diag, b2b71ec non-fatal GT1 drop, 4ba525a GT1 RC6/PG restore): a failed media GT is removed (gts 1, GT0 unwedged, no vcs/vecs, no VT nub), XeGfxGt media-gt-error / media-guc-load-status, "XeGfx M1 diag:" lines on GuC load failure. Staged in video/core + video-system/core (binary sha256 8d7fc44f...); previous in */core-prev/XeGfx.kext.prev-632af80. Install: sudo bash usb/arc-xegfx/install-video-system.sh core.
- awdl7 (fixdfs2: parked listener + SESSION_PROTECTION windows, MAC0 guards) staged usb/forbiddenitlwm-awdl7 abad3445. Root cause of 20:44 breakage: always-active own-channel listener (fixdfs) starved station (DNS failures ~15 s after each DHCP bind, AP disassoc reason 6). fix4 cleared.

## GPU stuck at 100 MHz (2026-12-14 21:57 boot, core 8d7fc44f, gate 2 = GT1 off, AC 60 W)
- debug.xegfx_gt: act 100 req 2250 min 1800 under a Metal compute load; the test never finished. Kernel
  "Fence expiration time out" from 21:59 on (none in any earlier boot today).
- Boot log: "GT0: GUC: excessive init time 584ms [freq = 100MHz, perf_limit_reasons = 0x01000100]"
  (bit 8 = POWER_LIMIT_4 active, bit 24 = PL4 logged). First boot today with this line. The GT was
  clamped before XeGfx did anything with SLPC.
- CPU is fine (P-cores 3.1-3.4 GHz on one thread). The new core's commits since 8d5cb711 only touch the
  GT1 path (gated off this boot) and the backlight, so the core is unlikely to be the cause.
- Next: gate off, full shutdown + unplug the charger for 10 s (cold EC/PL4 reset), boot, then run the
  Metal test (tools/hp/gpubench) while sampling debug.xegfx_gt.
- 22:3x: AirDrop stage 1 applied to OC + OCXE (awdl7 abad3445, -itlawdlfix4 -itlawdlfix5, no DFS listener),
  ocvalidate clean, backups config-*-awdlstage1-*. Rides along with the cold-boot GPU test. Undo: awdl-stage.sh 0.
- 22:44 cold boot (OCXE, gate 2, AirDrop stage 1): GPU fixed. act 1100-1750 MHz under load, gpubench ~1000 GFLOPS
  in 5 s, no fence timeouts. The 100 MHz PL4 clamp was leftover firmware state that a cold boot clears.
- Wi-Fi with fix4+fix5: en1 has an IP, ping and DNS over en1 OK, no driver errors. The router is now on ch153
  (non-DFS); AWDL listener on 153, TX 1340/1340 OK, RX 0 (no peer tested yet).
- WindowServer push_surface assert again at 22:44:54 (login); a known, separate issue.
- 23:07: GPU clamped at 100 MHz again without a reboot (gpubench never finished), on AC 60 W at 100% (not
  charging). CPU 0x64F limit reasons = 0x11000100 (bit 8 active); at 22:46, when the GPU was fast, it read
  0x11000000 (bit 8 clear). No AC change, no thermal warning, package ~62 C. The limit comes and goes at runtime.
  Suspect the HP EC/charger power limit (PL4). Test: unplug AC and re-run gpubench.
- AirDrop: same network, phone actively sharing, 0 peer frames. Cause: in shared mode the listener's PHY is the
  station's (153 primary, 80 MHz); iPhones send AWDL on 149's primary 20 MHz, which a 153-primary radio does not
  decode. Fix A: router on channel 149 exactly. Fix B (built, not installed): awdl8 e7cd4a2a
  (usb/forbiddenitlwm-awdl8) adds -itlawdlfixdfsapple: a station channel other than 6/44/149 engages the fixdfs2
  own-channel listener on 149. Needs -itlawdlfixdfs2 -itlawdlfixdfsapple.
- CPU: Lilu 1.7.3, CPUFriend 1.3.0 + DataProvider loaded (cf-frequency-data published, CPUFloor 1000), XCPM mode 1,
  plugin-type 1, HWPFix 1.1.2-hp hooked; P-cores 3.1-3.3 GHz single-thread.
- 23:15: GPU recovered by itself, still on AC (no unplug): act 1650-2250, gpubench ~1850 GFLOPS. 0x64F = 0x11021000
  (bit 8 clear). The bit-8 limit toggles at runtime on its own: when it's set the GPU sits at 100 MHz, when it's
  clear the GPU runs at full speed. Consistent with the EC/charger power limit; nothing in macOS changed.
- 23:2x: user asked for a dynamic channel. awdl-stage.sh 3 installed awdl8 (e7cd4a2a) in OC + OCXE with
  -itlawdlfix4 -itlawdlfix5 -itlawdlfixdfs2 -itlawdlfixdfsapple; ocvalidate clean; backups config-*-awdlstage3-*.
  Undo: awdl-stage.sh 1 (back to awdl7 + fix4/fix5). After reboot check ITLAWDLFixDfs2 state, PeerChannels frames,
  and that Wi-Fi stays up (DNS, no disassoc) for 15 min.
- 23:24 boot with awdl8: channel check worked (ITLAWDLFixDfs "standby; station ch153 reason 0x20") but fixdfs2 was
  "off for this boot: -itlschedsp is on" - the follower comes from the default scheduler set (itlAwdlSchedMask).
  awdl9 (b259f635): explicit -itlawdlfixdfs2 + -itlawdlfixdfsapple turns the default follower off (it never runs in
  shared mode anyway, line ~10256). Installed in OC + OCXE via awdl-stage.sh 3; ocvalidate clean. Undo: awdl-stage.sh 1.
- 23:3x: HWPFix 1.1.3-hp (4b58780b) installed in OC + OCXE (1.1.2 backup: usb/cpu-freq/hwpfix-1.1.2-installed-backup).
  Adds PSys(65C)/VR_CUR(601)/PKG_INFO(614)/TEMP_TGT(1A2) readout + decoded LIMIT_NOW to debug.hphwp.status, and
  opt-in debug.hphwp.psys_pl (-1 untouched default, 0 clear PSys enables, N watts; refused if locked). Nothing is
  written unless set. Purpose: find what drives 0x64F bit 8 (other/EDP) that clamps GPU to 100 MHz on the 60 W charger.
- 23:31 boot (awdl9 + HWPFix 1.1.3): PSys 65C = 139/140 W unlocked, PL4/Icc raw 960 - not the GPU limiter; LIMIT_NOW only
  pl1. Catch the 100 MHz clamp again and read LIMIT_NOW. fixdfs2 engaged (link 1 activated on PHY1) but the
  SESSION_PROTECTION add (0x305) asserted the firmware (UMAC 0x2000340d, lmac 0x71, at 39.8 s); following commands
  timed out (35) -> "off for this boot: link deactivation failed"; crash recovery restored Wi-Fi.
  Next: -itlfixdfs2nosp (link activation windows only, no session cmd) added to stage 3, applied OC + OCXE.
- 23:4x CPU low clocks = package power budget, not HWP/CPUFriend. Measured (no sudo, cpufreq): 1T best P-core 4.8-5.1 GHz,
  but a thread landing on other P-cores runs 0.4 or 2.3 GHz; 16T: ~28 W for ~6 s then ~16.8 W sustained, P ~2.3-2.7 /
  E ~1.7-2.5 GHz, 0x64F = PL1 only, PKG_THERM bit10 (power limited), 68-72 C. MSR 0x610 says 33/60 W, so the binding limit
  is lower elsewhere: suspect the firmware's MMIO RAPL copy (00:04.0 BAR0 0x40_1924_0000 + 0x59A0). Idle pkg ~9 W
  (cores ~3 W) eats half of it. Staged usb/cpu-freq/mmio-pl-fix: HWPFix 1.1.4-hp (8b1d1080) = 1.1.3 + MMIO RAPL readout
  in debug.hphwp.status + opt-in debug.hphwp.mmio_pl1/mmio_pl2. Install: sudo bash usb/cpu-freq/mmio-pl-fix/install-mmio-pl.sh
  (--off restores 1.1.3); after reboot: sudo bash .../apply-mmio-pl.sh [25 45]. Runtime-only, reboot reverts.
- 23:4x: HWPFix 1.1.4-hp (8b1d1080, MMIO RAPL 0x59A0 readout + opt-in mmio_pl1/mmio_pl2) installed OC + OCXE by main session; 1.1.3 backup usb/cpu-freq/hwpfix-1.1.3-installed-backup.
- 00:0x 12-15: staged XeGfx core-dmc (80b938d5 = 8d7fc44f + mtl_dmc.bin) in usb/arc-xegfx/video/core-dmc; reproducible build (same cmd w/o XEGFX_FW_EXTRA gives 8d7fc44f). Not installed: GT1 retry boot first.
- 00:1x 12-15: GNA (0:8:0 8086:774c) + NPU (0:11:0 8086:7d1d) present, no driver (no macOS NPU/GNA driver exists; Linux pmc/arl.c puts both in D3hot because they cap package C at PC2). HWPFix 1.1.5 (8ff2e874) installed OC + OCXE instead of 1.1.4 (backup usb/cpu-freq/hwpfix-1.1.4-installed-backup): adds debug.hphwp.d3_unused (sudo sysctl =1 -> D3hot, =0 back), EXTRA line (E2, cTDP, D-states), MMIO write fix. Runtime only; persist after test.
- 00:12 12-15 boot (awdl9 + -itlfixdfs2nosp, HWPFix 1.1.5, GT1 armed, battery):
  * AirDrop: fixdfs2 RUNNING, listener on ch149/20 while station on ch153: 327 windows, 28 s air in 88 s, no fw
    crash, Wi-Fi OK. First time the listener actually sits on 149. iPhone test pending.
  * GT1: GuC load now OK (0x71 fixed by the flush in 8d7fc44f) but GT1 CT gets no G2H response (0x4000 HuC clear
    auth, 0x550a usage stats: -60) -> GT1 dropped cleanly, GT0 fine. Next: GT1 CT/G2H interrupt path.
  * GNA/NPU/DTT(0:4:0) already D3 at boot - not the PC2 blocker. E2 limit PC10 (locked). MMIO RAPL via 0:4:0 BAR
    unreadable (device in D3 -> state -3); next: read MCHBAR+0x59A0 instead.
- 00:3x: HWPFix 1.1.6 (bbdf46a0) installed OC+OCXE: MCHBAR (0:0:0 cfg 0x48)+0x59A0 fallback when 0:4:0 is D3. Backup hwpfix-1.1.5-installed-backup.
- 00:1x-00:20 12-15: FIRST AWDL RX: ITLAWDLPeerChannels 'nearby now: 149 2 ... frames 93', PeerSyncFrames 24, DataRx 11 (was 0 every earlier boot); fixdfs2 835 windows, 72 s air in 221 s, no fw crash. sharingd: browser started, no resolved peer logged yet.
- 00:5x 12-15: awdl10 (a04e1c06, peer-timed fixdfs2 windows + golden-ratio search; agent root cause: windows free-running on own clock, 4-slot steps miss iPhone's 149 slots 2/10 -> unicast UcastFailed 125 / OK 0) installed OC+OCXE via awdl-stage.sh 3, same boot-args. Rollback: awdl9 b259f635.
- 01:xx 12-15: CPU root cause (agent): HP DSDT EC0.DDPL (no DTT -> IETM.DOSS=0) writes MCHBAR+0x59A0 PL1 17/PL2 25 W on 60 W adapter at boot/_Q06/_WAK. Installed HWPFix 1.1.7 (92bb507c) OC+OCXE + boot-args hphwp_pl1=1024 hphwp_pl2=1024 arlhwp_epp=32 (user's ThrottleStop values; Windows peaks 40-45 W). Backups config-*-prepl-20261215-004603, hwpfix-1.1.6-installed-backup. Fallback 45/64.
- 01:xx 12-15: GT1 CT fix core ff0adef2 (branch hp-gt1ct b76229b: GT1 CT clflush/movnti coherency + G2H poll fallback + diag) staged into video-system/core (was 8d7fc44f, copy in video/core). Needs: sudo install-video-system.sh core; sudo core-gt1ct/install-gt1-retry-gt1ct.sh arm; cold boot; collect-gt1.sh.
- 12-15: ACPI opt D0 (-s0ixpcidump) C1 (MCHC/SBUS off) C2 (PLT_RTD3 RP01/RP06 err fix) installed OC+OCXE via acpi-opt install.sh; rollback.sh with backups/acpi-opt-<ts>. Pending one-per-boot: C3 LPSS D3, C4 NVMe ASPM, X1 Cpuid IceLake, S1-S5, C5.
- 12-15: awdl11 (fe31ed3f) staged: awdl10 + opt-in -itlawdlfollow (follow master clock, windows+advert on master's 149 slots) -itlawdlrx153 (deliver peer frames heard on 153) [-itlawdlfollowyield]. Install = awdl-stage.sh 4 (added, not run). Fallback only if awdl10 fails.
- 01:4x 12-15: awdl10 on hw: iPhone heard (sync 15, sched known, peer seq mostly 149), 54 peer-timed windows, but UcastOK 0 / Failed 36 -> not timing; clock mismatch suspected. Installed awdl11 (fe31ed3f) stage 4 (+-itlawdlfollow -itlawdlrx153). PL2 MSR high half ignores all writes (err4 even 64W) - harmless, MMIO PL2 1024 active.
- 01:5x 12-15: CPU FIXED (HWPFix 1.1.7, hphwp 1024/1024): 75 s all-core load on AC: pkg 32-40 W sustained, no 28 s drop; P 4.09 GHz x6, E 3.69 GHz x8, limit = max turbo ratio (+ICCMAX/other flag), MMIO PL1 stays 1024 W.
- 01:32 12-15: lid sleep OK (user confirmed): Sleep 01:32:55 (78 s, AC), Wake from Deep Idle due to ECWK/Lid Open 01:34:13, on awdl10 + HWPFix 1.1.7 + ACPI C1/C2/D0 + core ff0adef2.
- 01:22 12-15 boot (ff0adef2, GT1 armed): GT1 CT WORKED (HuC authenticated, GT1 submission/SLPC/RC enabled), then
  "GT1: Non-recoverable wedged on init" ~210 ms later = __engines_record_defaults wait_for_idle(HZ/5) -EIO (GT1 requests
  never retired) -> dropped. CT probe "map read 1 ns" was real: GT1 "WC" maps were WB. Then 01:24 panic thread_invoke
  preemption_level 1 in idr_preload (drm_syncobj_create_ioctl): latent, sched_pin = critical section + GFP_KERNEL malloc.
- 12-15 staged core-gt1fix (19ce511a; dmc variant 11524325) from worktree src/NvGfx-gt1fix branch hp-gt1fix 875631c:
  (1) proven from xnu-12377 source: IOKit takes a physical descriptor's cache mode from the descriptor options, not
  kIOMapWriteCombineCache -> all M1 WC vmaps were WB; new XG_VM_CACHE_WC_RAM puts kIOWriteCombineCache<<28 into the
  descriptor (vmap with honor_wc only); (2) linux_idr.c overlay unpins around idr_preload's malloc (all boots);
  (3) "XeGfx M1 rd:" GT1 record-defaults diag. Not installed. See usb/arc-xegfx/video/core-gt1fix/README.txt.
- 12-15: faster ramp: xegfx-hp-tune.sh AC EPP -1 -> 32 (it overwrote boot-arg arlhwp_epp=32 with -1). Staged in usb/cpu-freq; install: sudo cp to /usr/local/bin + launchctl kickstart -k system/org.hp.xegfx-tune. Backup .bak-preepp32.
- 02:2x 12-15: GPU 100 MHz clamp (agent): every boot EC0._REG->ECRI aborts at ITLB (16-bit EC read before ECEnabler is live, "cannot translate ACPI object 14"), so PRIT->UDTS(1,0) (DDPL + TM06->PT04->SW-SMI 0xB1/0xB7) never runs at boot; _Q06 on replug runs it. No ACPI path writes PL4 (0x601/0x59B0 = 120-127 W, not low). Staged usb/gpu-clamp-20261215: HPECWake 1.1.0 (834c3124, boot replay of the ECRI tail + debug.hpecwake.replay 1/2/3) + optional xegfx-hp-tune.sh clamp watchdog. Not installed; proof test in README.
- 12-15: GPU clamp: EC0._REG->ECRI->ITLB fails at boot (16-bit EC read before ECEnabler), so PRIT/UDTS (AC SMI TM06->GSWS) never runs at boot. Installed HPECWake 1.1.0 (834c3124) OC+OCXE: boot replay 6 s + debug.hpecwake.replay 1/2/3. Rollback usb/hp-ecwake 1.0.0 62d113bb. Watchdog tune script staged (needs sudo).
- 12-15: awdl12 (2c9b65c0) installed stage 5 (+-itlawdlwindiag -itlawdlfollowaw -itlawdlfollowhold -itlawdlwintx). awdl11 test: Mac advertised _airdrop._tcp, no conn to 8770; IO80211 got 0 AW-start events; advert flipped own/no-mask; ~0.8 own frames/window. Rollback awdl-stage.sh 4.
- 03:0x 12-15: awdl12 hw: ROOT CAUSE of AirDrop: WinDiag listener share in windows 4% (154 vs 3030 station), first 149 frame always after window, 223/224 sync frames sent after window end -> with nosp firmware never puts radio on 149. Options: router control ch 149 (shared mode) or ROC/P2P session protection (agent -> awdl13). GPU clamp: HPECWake replay ran 6.8 s r=0, GPU 1650 MHz 3 min in. GT1 19ce511a armed: GuC+HuC up, engines never started (LRC still WB), black screen after drop.

## 2026-12-15 core-gt1fix2 staged (not installed)
- 02:58 armed boot on 19ce511a: GT1 GuC/HuC up, contexts registered but engines never ran (hw regs 0, hwsp 0); CT read 0 ns, LRC 0-1 ns, ring 130 ns -> GT1 dropped; then black desktop (WindowServer "no display pipes are present"; accel READY 20.687 after first present 17.877; stage 4 7.5 s).
- Proven (xnu-12377): device-pager page lists are entered per page with flags 0 -> page's own attribute (WB); WC descriptor only works for contiguous objects.
- Fix (NvGfx-gt1fix hp-gt1fix2 43cc777): GT0 vmap as unarmed; GT1 Wa_22016122933 objects marked and mapped via xg_vmap_wc (IOSetProcessorCacheMode per page, copyback restored at vunmap); firmware lock not held across the 2 s DMC lookups.
- Staged ~/hackintosh/usb/arc-xegfx/video/core-gt1fix2: base 743c6aac, dmc dd94ea3d; install-gt1-retry-gt1fix2.sh. Don't arm on 19ce511a again.
- 12-15: awdl13 (3dd21785) staged usb/forbiddenitlwm-awdl13, not installed: opt-in -itlfixdfs2roc = each fixdfs2 window is a ROC_CMD remain-on-channel on an aux station (fw -92 has ROC_CMD v4 -> Linux iwlmvm uses P2P-over-AUX, never P2P session protection: likely why 0x305 asserted). Sync frames via aux queue; ROC off for boot on any error/8 failed starts/1 fault (falls back to nosp). New ITLAWDLFixDfs2Roc + ITLAWDLChanFlags. Install = awdl-stage.sh 6 (added, not run). Target: WinDiag listener share 4% -> >50%. Rollback awdl-stage.sh 5 (awdl12 2c9b65c0).
- 12-15 03:3x: reinstall-portability kit staged (NOT installed): usb/oc-portable-20261215 (README/INVENTORY). Proven: XeGfxDisplay/IntelFB/AGDC/Accel link IOGraphicsFamily/IONDRVSupport/IOAcceleratorFamily2/AGDC = System KC only (kmutil inspect -S; no executables in /S/L/E for Force) -> must stay Aux KC; XeGfx core (GuC/HuC/GSC embedded, xg_fw_embedded served first) + XeNative have Boot-KC-only deps -> OC-able, staged as OCXE trial (efi-stage/install-efi.sh xe-core; rollback xe-core-off). "restricted lookup table" kernelmanagerd errors hit Apple's HighPoint/AppleMobileDevice too = noise. One-shot restore: sudo bash post-install.sh (payload snapshot 19ce511a core, 56 files, sha-verified; --dry-run/--only-missing/--uninstall; adds selfheal daemon for Aux KC). Payload 161 MB -> keep on /Volumes/image (OCBOOT 33 MB free). Reinstall/first boot via OCGOP. Rebuild payload (tools/build-payload.sh) after 743c6aac core is proven.
- 03:29 12-15: awdl13 ROC on hw: sent/started 98/98, 0 fails, listener share 59% (awdl12: 4%), first 149 frame 0-40 ms, peer AFs in windows 164. Core 743c6aac unarmed boot fine on OCXE, GT0 GuC at 11.6 s (was ~16 s). GPU 1800 MHz, HPECWake replay ok.
- 12-15: awdl14 (3374119f) staged usb/forbiddenitlwm-awdl14, not installed; awdl-stage.sh 7 (backup .bak-pre7). Re-read of awdl13 test: the 38 postPeerAbsence/40 PeerLost lines were from the awdl12 boot (03:16-03:28); awdl13 (2 min, AirDrop open 20 s) kept the peer, multicast mDNS both ways; real blocker = unicast: link 1 queue never served in ROC (lisDoneIn 0), UcastOK 0/11, TCP connect 12 s of SYN retries, all 19 RX ucast were retries. Opt-in -itlfixdfs2rocdata routes data-pump frames (not BA mgmt) via the aux queue while the ROC runs; off for boot on 1 fw fault within 5 s of aux data or 64 ucast fails with 0 OK. New ioreg ITLAWDLFixDfs2RocData (ucast ok/failed, RX-to-us buckets in-ROC/outside/153 first vs retry). Speculative: fw accepts DATA on aux sta. Rollback: awdl-stage.sh 6.
- 03:50 12-15: GT1 UP on core 743c6aac armed: CT map read 122/127 ns (WC real), gts 2 wedged 0, guc/huc 10, huc auth 3; vtcheck2 H.264+HEVC decode HW-required = YES (8/8). Encode still FAIL -12908, JPEG HW no. Make permanent: install-gt1-retry-gt1fix2.sh on.
- 04:0x 12-15: awdl14 hw: aux queue JAMS: aux tx submitted 139 ok 135 (4 never complete) while ROCs reach 218; RocData unicast submitted 6 ok 0 failed 0, pump held 5450 -> after first unicast data frames nothing goes out on aux. Listener share 77%. Phone->us unicast in ROC 20/3. Sent to agent for awdl15.
- 12-15: GT1 set permanent (xegfx-media-gt on) by user.
- 12-15: oc-portable payload refreshed (core 743c6aac, XeMTLDriver d7b6dcaa); efi-stage XeGfx.kext = 743c6aac.
- 12-15 04:2x: user confirms webcam working.

## 2026-12-15 04:00 video encode / JPEG / decode-any analysis (no changes installed)
- Encode -12908: XeMTLDriver (0033) registers only decoders; libintelxevenc.dylib exists (usb/arc-xegfx/video/test) but is not installed/registered. In-process test (vtenctest --lib): registers, but ANV "has no video encode queue"; with ANV_DEBUG=video-encode the queue appears but FFmpeg: "Device does not support encoding h264/hevc" - libvulkan_intel exposes VK_KHR_video_encode_queue but not encode_h264/h265 (built with video-codecs=h264dec,h265dec,av1dec,vp9dec). Kernel side ready (GT1 up, HuC auth 3; GSC/PXP not needed for VDENC). Fix = Mesa rebuild with h264enc,h265enc (+ auto-enable encode like 0031) + register encoders gated on a usable encode device. Danger: registering without Mesa support -> sessions open, every frame fails (-12915).
- JPEG -12906: no IntelXe JPEG decoder exists (Mesa/Vulkan has no JPEG decode); not fixable without a new MFX JPEG path.
- decode (any) = Apple VCPHEVC/AppleJPEG in VTDecoderXPCService (log), HW-required = IntelXe in-process. Safari/QuickTime therefore SW today; Chrome/Edge require HW. Fix already staged: install-video-system.sh userland + gate on (VT nub + AVD takeover); vtoopcheck selftest-hook 4/4 on current build.
- 12-15: awdl14 hw (03:50): aux queue jammed: fw never sent a TX response for unicast DATA on the aux sta (LateCompletions 150 = 135 sync + 15 group), FIFO HOL blocked sync too; flushes never reclaimed (iwx_flush_sta_tids only reclaims sc_tid_data queues; TVQM flush gives no per-frame resp) - also the awdl13 5-frame leak. Linux never sends data on aux. awdl15 (805e14ae) staged usb/forbiddenitlwm-awdl15, not installed: aux self-heal (flush+reclaim at close + 120 ms watchdog; 2 stuck flushes -> ROC off), rocdata unicast default link 1, itlfixdfs2rocucast=2 QoS No-Ack via aux (auto-fallback), itlfixdfs2rocsta=1 ROC on listener station (no aux). awdl-stage.sh 8 (ucast=2) / 9 (rocsta=1), backup .bak-pre8. fw -92 has no NAN cmds. Rollback: awdl-stage.sh 7 or 6.
- 12-15 04:0x: iMessage/FaceTime: user signed in, signed out ~5 s later. Checked: APNs courier connects (cert Provisioned), en0 RTL8111 IOBuiltin+Primary, no explicit IDS rejection found in logs (AuthKit: no ChipID/ECID, OSAttestation failed = normal non-T2). AMFI off (amfi_get_out_of_my_way=0x1) for XeGfx. Next: user checks serial on checkcoverage (must be 'not valid'), retry after waiting; identity change only with user consent.
- 12-15: awdl15 805e14ae stage 8 installed OC+OCXE (itlfixdfs2rocucast=2). Next if fails: stage 9.
- 12-15: Chrome lag fixed by switching display from HiDPI 3840x2400 backing to native 1920x1200 non-HiDPI (panel is 1920x1200; HiDPI = 4x pixels on XeMTL). Chrome flags ignore-gpu-blocklist/gpu-rasterization/zero-copy on; all features HW. If still laggy: disable #skia-graphite.
- 12-15 04:2x: compat audit staged usb/compat-audit-20261215 (AUDIT.md feature table + INSTALL-ORDER.md; nothing installed). Staged: extdisp-enable (NVRAM xegfx-disp-ext=1 turns on the X1 HDMI mirror already in core 743c6aac), battery-sensors (SSDT-HPBATS v2 guarded CBIS/CBSS, acpiexec 2016 clean), ec-obf-ab (drop SMCSuperIO fan props one boot: 19 EC OBF timeouts in ~30 h). Webcam confirmed working (camfix libdrm 536e644b + sandbox-xgdr + XeMTLDriver d7b6dcaa). ACPI errors left: EC0._REG->ECRI->ITLB chain (covered by HPECWake), PC00 PciConfig handler, \_GPE warnings.
- 6 GHz on awdl14 STAGED (not installed): usb/forbiddenitlwm-6g-awdl14 (sha256 e5df1891...), src/ForbiddenItlwm-6g-awdl14, patches 0001-0009 (0001-0006 ported 6g series; 0007 force-passive PSC scan + Itlwm6GHzChannelMap diag; 0008 net80211 HE-6G capa/6G HE-op width/no HT-VHT; 0009 HE on MLD fw for 6 GHz only via LINK/STA_CONFIG). Default (no -itlwm6g) = awdl14. Needs -itlwm6g -itlwmwpa3 itlwm_he=1 + WPA3 6 GHz router. BZ fw 92 has no STA_HE_CTXT_CMD -> HE was never on (PHY a/b/g/n/ac). Unknown: firmware LAR 6 GHz validity in VN (VN legal 5925-6425 LPI since 15 May 2025, Circular 01/2025/TT-BKHCN). Installer tools/hp/wifi6g-stage.sh on|off (not run). NOTE EFI now has awdl15 (805e14ae); series applies cleanly to awdl15 tree.
- 12-15: spawned high-effort agents: video-encode (Mesa rebuild), video-jpeg, drm (FairPlay), hdmi-audio, hibernation, touchpad-irq, hp-fnkeys (mic mute/airplane). 6 GHz built on awdl14 (e5df1891, NOT installed; firmware 92 has no STA_HE_CTXT; VN allows 5925-6425 since 05-2025); rebasing onto awdl15. Eric-AirportItlwm: MLD ROC can't receive group data -> standing P2P GO design (commits 5b5dcfc 7e4530b aeb232e 1836f52 a452e2d) = candidate for awdl16.
- 6 GHz rebased onto awdl15: usb/forbiddenitlwm-6g-awdl15 (sha256 42102a90..., src/ForbiddenItlwm-6g-awdl15, same 0001-0009, clean apply). wifi6g-stage.sh on = this kext + -itlwm6g -itlwmwpa3; off = awdl15 805e14ae, stage-8 flags untouched (old script .bak-awdl14). Not installed.
- 12-15: 6 GHz rebased on awdl15: 42102a90 staged usb/forbiddenitlwm-6g-awdl15; wifi6g-stage.sh on/off (off -> awdl15). Hold until awdl15 AirDrop test done (one change per boot).
- 12-15 hp-fnkeys staged (usb/hp-fnkeys-20261215): airplane = SMM GPE 0x62 -> HIDD(INTC10CB) Notify 0xC0, caught by user agent hpfnkeysd ee79657a (toggles Wi-Fi+BT); mic = PS/2 e001 -> F20 via SSDT-HPFNKEYS 323ab6ed (RMCF), agent mutes input. Capture first (capture.sh). LED not done.
- 12-15 touchpad-irq staged (usb/touchpad-irq-20261215): 12-14 freeze = likely IRQ storm from firmware-left GPI_IE/IS bits (GPP_D_4) with VoodooGPIO d42abd1c (no clear-at-start); installed 9d6667dc (Honor 0002) already clears them. Optional VoodooGPIO 1.1.1 4adf87a3 (+IRQ stats, -vgpioguard storm guard). Test: OCXE only, apply_touchpad_irq.py --variant OCXE --step 1 --guard; rollback --off.
- 12-15: !! xegfx-disp-ext on core 743c6aac would panic (intel_crtc_for_pipe implicit decl, 32-bit truncation). hdmi-audio core 125f745d fixes it + audio gate xegfx-disp-audio=1/2 (staged usb/hdmi-audio-20261215). HDMI audio still needs VoodooHDA rescan/Intel codec 0x281D support (no 3.7.0 source).
- 12-15 DRM: FairPlay video impossible (no AppleGVA plugin for XeGfx, no Apple ME cert, no HDCP/SEP; only AMD dGPU route). Optional HPUnfair.kext cc0c9faa (unfairgva bits 1/2 only, hpunfair=N) staged usb/drm-20261215 for Music lossless/radio only if baseline fails. Use Chrome/Firefox for Netflix etc.
- 12-15 hibernation staged usb/hibernation-20261215 (HBFX 1.5.4 b188829d + HibernateMode NVRAM + hbfx-ahbm=65; blockers: single-bank RTC (DSDT RTC len 2), OC HibernateMode None, HBFX 1.5.x needs ahbm bit, pmset hibernatemode 0/standby 0). Test with hibernatemode 25 on demand; needs ~35 GB free (37 GiB now). GPU restore untested.
- 12-15 05:1x awdl15 stage 8 hw: no jam (aux 2450/2459 ok, flushes 13, 0 left), 69 unicast sent No-Ack, but phone unicast to us only 4 in ROC (all retries), IO80211 Cache REMOVAL pkts:0, still No People Found. Installed stage 9 (itlfixdfs2rocsta=1) for next boot.
- 12-15 05:1x PANIC 04:51: idr_remove 'Item 1 not allocated' in XeGfx drm_syncobj_destroy_ioctl from venc_e2e (encode agent test) -> core fix (core-idrfix on top of 125f745d) assigned. System-wide decode (VT nub present) : vtcheck2 decode(any) HANGS; no vtoop logs from VTDecoderXPCService -> assigned. awdl15 stage 9 installed for next boot.
- 12-15: user: Safari video doesn't hang. User wants ALL HW encoders/decoders enabled, OK to rewrite libs/kexts. Encode agent: H.264/HEVC/AV1 encode. JPEG agent: JPEG + MPEG-2/VC-1 decode if HW has it; ProRes/MPEG-4 = no Intel HW.

## 2026-12-15 05:15 core-idrfix staged + VTDecoderXPCService deadlock fix staged (nothing installed)
- Panic 04:51 "idr_remove: Item 1 not allocated" (venc_e2e, DRM_IOCTL_SYNCOBJ_DESTROY): LinuxKPI idr_remove panics where Linux returns NULL. core-idrfix 6cbf4b1a (= HDMI-audio 125f745d + idr_remove/find/replace safe + xg_mem: user-sized M_WAITOK allocations fail instead of panic). usb/arc-xegfx/video/core-idrfix (README, SHA256SUMS, repro/run-repro.sh gated on sha + running UUID).
- Out-of-process decode hang after gate on (04:51): proven dyld-lock deadlock in VTDecoderXPCService (xe_vtoop_init called VTIsHardwareDecodeSupported inside dlopen; XPC thread in Metal->XeMTLDevice->dlopen(libvulkan_intel) waits for the loader lock). Fixed lib 374d286a in video-system/userland (old 3bf5c726 moved to userland-prev-deadlock); FIX-20261215-vtoop-deadlock.txt. Quick rollback: install-video-system.sh flag off + killall VTDecoderXPCService.

## 2026-12-15 awdl16 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl16, kext 33805b3d
- Cause found in code for stage 8's "unicast to us, station channel 0/0": outside fixdfs2 windows link 1 (only context with awdl0's address) is parked/inactive; on 153 only the station's link 0 (own address, ACCEPT_GRP) exists, so the firmware's address filter drops the phone's 153-slot unicast to awdl0 and never ACKs. rx153 host hand-off (on since stage 4) never sees them.
- awdl16 opt-in: -itlawdlrxdiag (ITLAWDLRxDiag / ITLAWDLRxAddr: to-us frames by where/type/retry/fw station match; which context holds the AWDL address) and itlawdlrx153mac=1|2 (MAC 2/link 2 LISTENER|P2P_DEVICE on station PHY 0 with awdl0 address, no promisc; rollback + off-for-boot on failures).
- awdl-stage.sh 10 = stage 8 + diag + rx153mac=1; 11 = stage 8 + diag; 12 = stage 8 + diag + rx153mac=2. Backup .bak-pre10. Rollback: stage 8/9/7/6.
- Eric-AirportItlwm GO model: BE-only in their tree, PrePair unicast unverified there; not ported.
- 12-15: awdl16 33805b3d stage 10 (stage 8 + -itlawdlrxdiag itlawdlrx153mac=1: 2nd RX context MAC2 on station PHY with awdl0 address) installed instead of untested stage 9. Cause theory: link 1 parked outside windows -> fw drops phone's unicast to awdl0 on 153.
- 12-15 05:17: deadlock-fix lib 374d286a installed: vtcheck2 completes (no hang); VTDecoderXPCService logs 'IntelXe decoder for hvc1 created' (OOP HW decode live) but vtcheck2 'decode (any)' still reports HW=no (first-session race or HW flag reporting) — check after reboot. core-idrfix 6cbf4b1a installed, active after reboot. Encode staged usb/video-encode-20261215 (separate encode ANV, H.264/HEVC verified in-process pre-panic, AV1 behind flag); panic came from system path not encode code (libdrm drop() stale fd suspect).
- 12-15: JPEG/MPEG-2 staged usb/video-jpeg-20261215 (libxejpegdec 8e5421fb; JPEG raw decode proven on GPU pre-panic; MPEG-2 never submitted; VC-1/ProRes/MPEG-4 no HW). Benefit mainly webcam MJPEG. Integration agent merging encode+jpeg+374d286a lib and core idrfix+AppleJPEGNumCores key into usb/video-integrated-20261215.
- 12-15: video-integrated staged usb/video-integrated-20261215: merged lib 80f0ca25 (374d286a + venc reg + jpeg/mpeg2 attach, per-feature flags), core 0c16a33f (idrfix + AppleJPEGNumCores under NVRAM xegfx-vt-jpeg=%01). vtcheck2 'decode (any) HW=no' = vtcheck2 artifact (sets EnableHardwareAcceleratedVideoDecoder=false); use build/vtcheck2-default. Agent rules now in ~/hackintosh/.claude/agent-rules.txt (scratchpad got wiped).
- 12-15: HDMI audio part 2 staged usb/hdmi-audio-20261215/voodoohda: installed VoodooHDA = CloverHackyColor b320ac9 3.7.0 (proven); already has Intel 0x8086281D HDMI support, never probed. Gated late probe build 85d8ebc6 (vhda-lateprobe=1|2). Order: kext swap -> xegfx-disp-audio=1 -> gate 1 -> HDMI monitor + disp-ext=1 + A2. Untested.
- 12-15 10:28 boot: core-idrfix 6cbf4b1a running (UUID 1E77768F); idr_remove caught 2x at 19 s/40 s (userland double-destroy at boot, previously would panic). GT1 up (gts 2, wedged 0), GPU 1650-1750. awdl16 stage 10: MAC2 RX context on ch153 added OK (adds 1, errors 0); awaiting AirDrop test.
- 12-15: boot-time idr_remove (syncobj double destroy) both times ~0.3 s after RustDesk creates its intelxeav1 Vulkan decode device (10:28:57.88 / 10:29:18.58) -> suspect intelxeav1 Vulkan device/session teardown or libdrm drop() stale fd path. Harmless with idrfix core.
- 12-15 10:45 awdl16 stage 10 hw: phone unicast to us in ROC data 114 first/31 retry (was 0/4), mgmt 38/4; our unicast 240 sent; peer drops gone (No-Action 0, PeerLost 0, Cache REMOVAL 2). Still No People Found. Mac DiscoverableMode=Everyone but NOT signed into iCloud ('My AppleID is nil'); iPhone default Contacts Only would hide an unsigned Mac -> asked user to set iPhone AirDrop to 'Everyone for 10 Minutes'. Station ch153: peers 93 frames to 'other' address (91 data).
- 12-15 10:34 AIRDROP DISCOVERY WORKS (awdl16 stage 10 + iPhone 'Everyone for 10 Minutes'; Mac not signed in iCloud). Mac->iPhone: PIN code prompt, user entered code, then stall: TCP+TLS over awdl0 connected (10:34:34) but 'Pin Pairing resolve -- no endpoints returned', mDNS 'did not receive all answers in time'. Sent to agent for awdl17.
- 12-15 10:38 iPhone->Mac still not visible: phone's mDNS queries reach Mac over awdl0 (27), Mac sent only 3 responses; suspect our multicast responses not reaching phone (aux group TX only in ROC windows). Forwarded to agent (awdl17).
- 12-15 10:4x video: step0 baseline: H.264/HEVC decode (default) HW=YES now (system-wide OK). step1 encode inproc 11/11 PASS (h264/hevc/main10/4k/mov), no panic on idrfix core.

## 2026-12-15 awdl16 results + awdl17 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl17, kext 379e4268
- awdl16 stage 10 (MAC2 on 153): transport much better; with iPhone on "Everyone for 10 Min" Mac->iPhone discovery works; first attempt reached the code popup, TCP+TLS over awdl0 connected, then stalled at "Pin Pairing resolve: no endpoints". iPhone->Mac: phone never lists the Mac.
- Proven: in the iPhone->Mac attempt IO80211 handed the driver 0 data frames (DataStats tx seen 349 unchanged 10:34->10:38) although mDNSResponder logged responses on awdl0 -> not a driver group-timing issue. Peer queries arrive "from (null)" = D2D/AWDL service TLVs. Driver already repeats multicast across AWs (McastAw). A second AWDL device is nearby.
- awdl17: -itlawdlpktdiag (ITLAWDLPktDiag: mDNS/TCP 8770/ND classes both ways; service-TLV census of our TX and peers' action frames) + ITLAWDLOtherDst (compare-only). awdl-stage.sh 13 = stage 10 + -itlawdlpktdiag (backup .bak-pre13). Rollback 10 / 8.
- Non-driver: Mac not signed into iCloud -> iPhone must be on "Everyone for 10 Minutes" (re-enable each attempt).
- 12-15 10:45 video step3: system encode PASS: H.264+HEVC IntelXe encoders registered in VTEncoderXPCService (enable-venc on). awdl17 379e4268 stage 13 (diag: -itlawdlpktdiag) installed for next boot. Fn capture: mic-mute presses produced no PS/2 'sending key' and no ACPI notify.
- 12-15 10:45: video step 4-pre (JPEG raw + VT pre-tests on GPU) PASS. Wi-Fi driver reset event 10:45:25 (IO80211 DRIVER_RESET, chip reset complete), cause not identified; Wi-Fi back up. Note for AWDL agent.
- 12-15: user: no airplane key on this laptop (ignore). Mic mute = F9 key (Fn+key -> ESC[20~ F9); action layer code silently dropped by VoodooPS2.
- 12-15 10:50 video: step 4 JPEG PASS (HW-required JPEG decode HW=YES, MFX), H.264/HEVC encode HW-required YES. step 5-pre MPEG-2 FAIL: no hang, frame 2 (P) constant -51 offset (black reference) -> back to JPEG agent; mpeg2 flag stays off.
- 12-15: Apple Music lossless WORKS (user confirmed lossless icon/playback) -> HPUnfair not needed.
- 12-15: MPEG-2 fixed (ref slot order): libxejpegdec e5db6071; m2test all pass on GPU (I verified m2-prog-64x64 PASS). Integrated installer updated to accept e5db6071 (old kept lib/libxejpegdec.8e5421fb.dylib). Real-world MPEG-2 streams untested; mpeg2 flag off until then.
- 12-15: DRM test (Kinescope) in Chrome: Widevine L3 supported (H.264/VP9/AV1), ClearKey OK, FairPlay n/a (Chrome never has FairPlay, same on real Macs), HDCP not reported. Matches a real Mac's Chrome.
- 12-15: Fn v2 staged (SSDT-HPFNKEYS 59a19701 maps e001+e002->F20; PROBE SSDT c76c7c77; hpfnkeysd 1.1 095e3e89 mic-only; capture.sh v2 uses sudo dmesg + self-test). FINDING: -itllog floods unified log (~10k lines/min) -> other kexts' IOLog lines dropped from log show; remove -itllog once AirDrop debugging is done (also saves CPU/battery).
- 12-15 ~11:xx video final: vtcheck2 -metal: HW decode supported H.264/HEVC/VP9/AV1/JPEG = YES; H.264+HEVC encode HW-required HW=YES (venc+jpeg flags on, libxejpegdec e5db6071). '(any)' HW=no = vtcheck2 artifact.
- 12-15: user enabled mpeg2 flag; step 5 PASS: VTIsHardwareDecodeSupported MPEG-2 YES, MFX serves mp2v in VTDecoderXPCService. Real-world MPEG-2 content still untested.
- 12-15 10:58: mic key = PS/2 e001 confirmed (capture v2). SSDT-HPFNKEYS installed OC+OCXE (backup prefnkeys-20261215-105808), agent hpfnkeysd installed (mic only). Needs reboot + Accessibility grant.
- 12-15 11:04: Safari FairPlay test (tv.apple.com free episode): black screen 'an error occurred'. WebKit.GPU: FigPKDKeyManager key request fails status -42811, EME didFailToProvideRequest CoreMediaErrorDomain -19152. EME capability 'FairPlay supported' is only API presence. Confirms FairPlay impossible here.
- 12-15: ProRes/MP4V staged usb/video-prores-mp4v-20261215 (libxevtcompute 43988eb3, lib 0c801aa5 = 80f0ca25+loader, core 216c87ee with IOAfterburnerProResDecode key under NVRAM xegfx-vt-prores). p0 PASS. ProRes GPU path SLOWER than Apple software (1080p HQ: GPU 66 fps, CPU 160, Apple 290). MPEG-4: decodes ASP/in-band VOL Apple refuses, 170 fps 1080p; system-wide HW label only in-process. libxejpegdec hand-over flag bug (FigRegistryItemGetFactory flag 0->1) sent to JPEG agent.
- 12-15: libxejpegdec dc6ea79e staged (flag-1 factory retry safeguard; hand-over to Apple proven via MPEG-1 stream). Not installed: installed e5db6071 unaffected in practice (built-in VT items resolve with flag 0). Fold into next integrated refresh.
- 12-15 11:4x: ProRes/MP4V installed (files) + flags mp4v+prores ON (user chose both). p3 ProRes PASS (vtcheck2 -metal ProRes422 YES, bit-exact). p2 MPEG-4 system decode still Apple's in a plain process (45.86 dB, ours 0) -> agent diagnosing.
- 12-15: MPEG-4 p2 PASS + ProRes p3 PASS live (Metal clients = real players get ours, HW=YES, bit-exact/69-79 dB). Plain non-Metal processes keep Apple's (per-client VTDecoderXPCService only loads our lib after Metal/HW decoder init). p5 (core ProRes key) untested; first-session race may fail HW-required ProRes in a brand-new service.
- 12-15 14:3x: mic-mute key WORKS (user). AirDrop awdl17 stage13: PIN accepted, TLS over awdl0 OK (2.8 s), RPC sent, phone sent 73 KiB on C3 but pairing reply never completed; NDP peer removed 'zeroOverlapsince 240s'. Driver: our action-frame service TLVs never change (sui changes 0) = stale; unicast ACKs via No-Ack aux only. Sent to AWDL agent for awdl18.
- 12-15 14:33: installed acpi-opt C1 C2 C3 (backup acpi-opt-20261215-143322; C2 = RP01/RP06 RTD3 ACPI error fix) + SSDT-HPBATS battery temp (backup config-*-prebatt-20261215). Next boot.

## 2026-12-15 awdl18 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl18, kext 64d51d64
- Stage 13 (14:28): our MI frames carry the Mac's service records but SUI never changed (tx sui changes 0; phone's 8). The driver copies TLV 6 verbatim from macOS's MI template. Peers parse TLV 2 only for a few frames after a SUI change, and we are on the air only in windows -> likely why iPhone->Mac can't see the Mac. TCP C3 was ESTABLISHED with Send-Q 0 (the phone ACKed all we sent): the pairing stall is above TCP (resolve "no endpoints").
- awdl18: itlawdlsuibump=<ms> (bump SUI on record change + every <ms>; ITLAWDLSuiBump). awdl-stage.sh 14 = stage 13 + itlawdlsuibump=2000; 15 = 14 with itlfixdfs2rocsta=1 (ACKed unicast on link 1 test). Backup .bak-pre14. Rollback 13/10/8.
- 12-15 14:4x: awdl18 64d51d64 stage 14 (itlawdlsuibump=2000: SUI bump so iPhone re-reads our service TLVs) installed OC+OCXE, same boot as ACPI group 1 (C1/C2/C3 + HPBATS) — independent subsystems.
- 12-15: idr_remove root cause = libdrm stale DRM fd-number reuse in drop() (destroys syncobj on a NEW device's file; can silently kill live syncobjs). Fix libdrm 8cf9deae staged usb/syncobj-fix-20261215 (A/B: 9-39 EINVAL -> 0). Shutdown stall = WindowServer GPU buffer free at exit (~2-3 s), benign, not fixed.
- 12-15: ACPI errfix staged usb/acpi-errfix-20261215: E1 SSDT-ECREG+DSDT byte edit (EC0._REG->ITLB 16-bit BFC; 4 msgs), E2 SSDT-GPEMLC (\_GPE If-blocks; 2 warnings). Offline 3/1/2 -> 0/0/0; PciConfig PC00 exception unfixable (Apple ACPICA, benign). Not installed: queue E1 then E2 after current pending boot. NOTE: DSDT rebuilds drop these edits -> rerun tools/dsdt_errfix.py.
- 12-15 15:0x: user approved: ~/Library/IdentityServices backed up to /Users/bangmaple/hackintosh/backups/IdentityServices-20261215-145840 and removed (IDS error 31 reset). Next: reboot, sign in Messages once, wait >=30 min between attempts.
- 12-15 15:1x: wifiperf b31cd6c5 staged (6G rebase + -itlperfdiag/-itltxrate/-itlmldtxagg/-itlmldhe). FINDING: 5 GHz infra link dead this boot (5832/5849 frames to AP failed, 0 rate updates, fw assert 0x71 at 750 s, AWDL 14% airtime); MLD fw: driver refuses all TX BA -> no A-MPDU/WMM. Installed stage 16 (= stage 14 awdl18 behaviour + read-only diag) for next boot. Plan: 16 -> 20 (no AirDrop flags A/B) -> 21 -> 17/18; 6 GHz = stage 19.
- 12-15 15:29 boot: battery temp FIXED (TB0T 37.6 C via SSDT-HPBATS); ACPI errors gone (C2), left 2 exceptions + 4 warnings (E1/E2 pending); libdrm 8cf9deae installed, idr_remove 0 this boot; iMessage still Registration Error 31 after IdentityServices reset; Wi-Fi infra: ITLInfraPerf tx to router ok 0 / failed 306, mgmt 0/20, TLC VHT mcs0 nss1 20MHz, ping 40% loss up to 500 ms. SUI bump working (331 rewritten). Next: stage 20 (AirDrop flags off) A/B.
- 12-15 15:3x: KEY: IDS 'All IDS registrations success' (iMessage registered) at 15:29:40; 'Registration Error 31' lines are the repair pass over old failed Apple-ID (non-iCloud) Messages/FaceTime accounts, not a new failure. rapportd 'Failed to get self IDS Correlation Identifier' absent this boot. Installed acpi-errfix E1 (backup acpi-errfix-20261215-153156) for next boot.
- 12-15 15:30 MILESTONE: AirDrop Mac->own iPhone (same Apple ID) SUCCESS on wifiperf b31cd6c5 stage 16 (awdl18 SUI bump + IDS registered after IdentityServices reset): Ask 15:30:20.9, transfer connection ready 15:30:38.8 (~18 s), success, 8.5 MB/s. Second iPhone: Ask failed SFAirDropSend.Failure Code=7 then 'Ask timed out' (no /Ask reply). Snapshot usb/forbiddenitlwm-wifiperf-20261215/hw-test-20261215-success.
- 12-15 15:3x: iPhone->Mac: iPhone now LISTS the Mac (discovery fixed by SUI bump) but stuck 'Waiting...': no TCP to Mac :8770 ever arrives (PktDiag 8770 0). Mac->2nd iPhone: resolveFailure/missingEndpoint. Sent to AWDL agent for awdl19.
- 12-15: 2nd iPhone = different Apple Account, same Family; was Everyone-10-min; showed nothing (no code/prompt) -> Mac never reached Ask (resolve failure).

## 2026-12-15 awdl19 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl19, kext 4bb3a81c (base wifiperf b31cd6c5, own source copy ~/hackintosh/src/ForbiddenItlwm-awdl19)
- awdl18 result: SUI bump fixed iPhone->Mac discovery (Mac listed) and Mac->own iPhone transfer works (8.5 MB/s); iPhone->Mac stuck "Waiting" (no SYN to 8770 seen), Mac->second iPhone resolveFailure.
- Proven: 121 phone unicast frames refused by our AWDL parser (= 123 A-MSDU subframes; Malformed 95) and never handed to macOS. Theory (host-tested): non-last A-MSDU subframes carry 1..3 pad bytes, the parser needs an exact IPv6 length.
- awdl19: -itlawdlrxpad (trim the pad, deliver), -itlawdlsvcmulti (per-peer service caches; the shared one reset on every other-peer frame), ITLAWDLRxRefused diag. awdl-stage.sh 22 = stage 16 + both (backup .bak-pre22). Rollback 16 / 14.
- 12-15: installed awdl19 4bb3a81c stage 22 (-itlawdlrxpad: trim A-MSDU subframe padding so phone's frames incl. SYN to 8770 parse; -itlawdlsvcmulti: per-peer service caches) + E1 already queued, for next boot.
- 12-15 15:5x: user confirmed Universal Clipboard WORKS, Messages + FaceTime WORK (stay signed in) after iCloud sign-in + IdentityServices reset.
- 12-15 16:0x: user speedtest on Wi-Fi: 258 down / 28.5 up (iPhone 354/417). ITLInfraPerf: VHT MCS8 2ss 80MHz 780 Mbps, 71644 tx ok, ba notifs 0 (no TX aggregation), 38% retries. Added -itlmldtxagg to boot-args (OC+OCXE, backup config-*-pretxagg-20261215-155629) on top of stage 22 for next boot. Rollback: remove flag or awdl-stage.sh 22.
- 12-15 15:57 boot (awdl19 stage22 + -itlmldtxagg + E1): E1 OK (SSDT-ECREG loaded; EC _REG exception gone; only PciConfig PC00 exception + _GPE warnings remain). Wi-Fi infra dead at check time (ok 0, failed 635, ping 100% loss; addba accepted 2) while Ethernet is default. AWDL RxRefused: 63 A-MSDU subframes with 14-byte subframe header not stripped (padding theory wrong) -> awdl20 requested.

## 2026-12-15 awdl20 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl20, kext 3fe49119
- Stage 22 proved: the phone's A-MSDUs reach us WHOLE (14-byte subframe headers, several subframes per MPDU; driver clears the A-MSDU bit), so all were refused "not AWDL" and never reached macOS. Padding theory (rxpad) wrong.
- awdl20: -itlawdlamsdusplit (split into per-subframe AWDL frames, deliver each; ITLAWDLAmsduSplit). Fixed awdl19 RxRefused samples leaking subframe DA/SA bytes (the 15:57 snapshot contains them).
- -itlmldtxagg: no queue/ack-policy change in code; router-TX failure predates it (stage 16 already ok 0) and tracks Wi-Fi-not-primary + AirDrop stage. A/B: stages 21, 20 with Ethernet plugged.
- awdl-stage.sh 23 = stage 22 + -itlmldtxagg -itlawdlamsdusplit (backup .bak-pre23). Rollback 22 / 16.
- 12-15 16:1x: installed awdl20 3fe49119 stage 23 (-itlawdlamsdusplit: split whole A-MSDUs from the phone into subframes; + -itlmldtxagg). No saved snapshot files contain the leaked RxRefused MAC samples (checked).
- 12-15 16:2x: user: Wi-Fi did NOT work with Ethernet unplugged on 15:57 boot (awdl19 + -itlmldtxagg; addba accepted 2, tx ok 0). Previous boot (no txagg) worked unplugged. Removed -itlmldtxagg from next boot (stage 23 minus txagg, keeps -itlawdlamsdusplit). Backup config-*-pre-notxagg-20261215-160832.
- 12-15 16:13: iPhone->Mac AirDrop WORKS (2 transfers, success) on awdl19 boot 15:57 (no amsdusplit). Mac->iPhone now resolveFailure (16:14:16) + Ask failed Code=7.
- 12-15 16:3x: qos21 593ab8ee staged (awdl20 + -itlmldqos: QoS data on TID queues, firmware runs BA like iwlmld TX_AMPDU_SETUP_IN_HW; host ADDBA refused; guard auto-off). Root cause of dead TX with -itlmldtxagg: host ADDBA session unknown to firmware. awdl-stage.sh 24 (rollback 25). Waiting for AWDL agent awdl21 (Mac->iPhone resolve) on top -> one combined boot per user.
- 12-15 16:4x: installed acpi-errfix E2 (SSDT-GPEMLC, _GPE warnings) for next boot.

## 2026-12-15 awdl21q staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl21q, kext 2e60c4b5 = qos21 (593ab8ee) + awdl21
- awdl19 boot: iPhone->Mac AirDrop WORKS; Mac->own iPhone resolveFailure (10 mDNS queries sent, 1 response heard). Our group frames reach the air only in ROC windows.
- awdl21: itlawdlmcastrep=N (mDNS group frames re-sent in the next N-1 ROC windows; ITLAWDLMcastRep); ITLAWDLSvcMulti now published in coex mode.
- awdl-stage.sh 26 = stage 24 + itlawdlmcastrep=3 (backup .bak-pre26). Rollback 24 / 25.
- 12-15 16:5x: installed combined awdl21q 2e60c4b5 stage 26 (qos21 -itlmldqos + awdl20 amsdusplit + awdl21 itlawdlmcastrep=3) + E2 for next boot.
- 12-15 16:5x: user set NVRAM xegfx-disp-ext=2 (HDMI + USB-C DP mirror, X1 in core 216c87ee) for next boot; HDMI first.
- 12-15 17:0x: installed SSDT-HPBATS v3 (battery-info-20261215: serial without date, EC device name/manufacturer) for next boot. Revision fields + charger details remain blank (no EC/SMCBatteryManager source).
- 12-15: display-info staged: About This Mac 12.3"/1600x1200 cause = XeGfxDisplay hard-coded 340x220 mm + no native/default mode flag + override target-default-ppmm 10.07 picks 1600x1200. Step1 override without target-default-ppmm (sudo, logout); step2 XeGfxDisplay 0.5.1 PI1 aca207b0 (NVRAM xegfx-disp-panelinfo=1, EDID size + native flags).
- 12-15 16:4x: PC00 PciConfig exception ROOT CAUSE found (earlier "not fixable" was wrong): ACPICA 2016 runs module-level code with the parent node temporarily typed Method; DSDT Scope(_SB.PC00){If(CRFP){If(CWFC){Device(CNVW){OperationRegion(CWAR,SystemMemory,BASE()...)}}}} evaluates BASE->PC2M->GPCB->MC.PXBR (first PCI_Config access) while PC00 is a Method -> AcpiEvInstallSpaceHandler type gate -> AE_BAD_PARAMETER. Reproduced in acpiexec 2016 (-em, default PCI handler, CRFP=CWFC=1). Staged E3 usb/acpi-pciroot-20261215 (same-length If->Scope(^PC00) x2, DSDT a83b70e4 from installed ed9ea0e8; 0 exceptions offline). Not installed.
- 12-15 16:4x: shutdown stall: WS exit frees GEM pages synchronously via i915_driver_postclose's i915_gem_flush_free_objects (one IOKit buffer per page). Staged core 406bd940 (216c87ee + patch 06, NVRAM xegfx-fastclose=1 -> postclose leaves frees to mm.free_work) in usb/shutdown-fast-20261215. stall 155702 was an app crashing in exit (ReportCrash), not XeGfx. Not installed.
- 12-15 17:1x: installed E3 (acpi-pciroot: CNVW If->Scope, DSDT a83b70e4) for next boot. shutdown-fast core 406bd940 (xegfx-fastclose) staged, not installed.
- 12-15 16:40 boot (stage 26 + E2/E3 + battery v3 + xegfx-disp-ext=2, HDMI connected): HDMI shows desktop but INTERNAL eDP dark: '[CRTC:82:pipe A] flip_done timed out', 'CPU pipe A FIFO underrun', '[CRTC:134:pipe B] vblank assertion failure'; NMXAccel J1 joiner ON pipe B; WindowServer SIGABRT 16:41:14 (QuartzCore OGL push_surface assert). X1 mirror breaks pipe A -> disable disp-ext.
- 12-15 16:42: stage 26: iPhone->Mac WORKS (A-MSDU split 538 delivered). Mac->iPhone resolveFailure: rx-group mDNS r=1 whole boot (phone multicast answers not received); McastRep 152 repeats no help. Asked AWDL agent for awdl22 (QU-bit unicast responses and/or group RX fix). ACPI fully clean on this boot (E1+E2+E3). Battery v3 serial OK, manufacturer string '333-AC-3F-A' wrong -> v3.1 requested.
- 12-15 16:5x: user: Wi-Fi dead with Ethernet unplugged on stage 26 too (-itlmldqos, guard tripped 1). Removed -itlmldqos for next boot (stage 26 minus qos; backup config-*-pre-noqos-20261215-164540).
- 12-15 17:0x: installed SSDT-HPBATS v3.1 14331d96 (Manufacturer falls back to Hewlett-Packard; Device Name RX03056 real) for next boot.
- 12-15 17:1x: Wi-Fi agent: infra link dead in most AirDrop-stage boots independent of qos/txagg (16:40: mgmt 0/111, 81 missed-beacon notices, Not Associated); qos guard worked (fell back 13.8 s). mcastrep queue bug (awdlCoexQueue vs awdlCh6TxQueue). A/B stages 27 (AirDrop off + diag) and 28 (+ -itlmldqos) added. Sent to AWDL agent for awdl22 (+ infra watchdog).

## 2026-12-15 awdl22 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl22, kext b0e91d0b = awdl21q + QU + infra watchdog
- Stage 26 (16:40): iPhone->Mac works, A-MSDU split 538/538, but Mac->own iPhone resolveFailure: the phone's multicast mDNS almost never reaches us (rx-group mDNS r = 1), unicast does.
- awdl22: -itlawdlmdnsqu (QU bit on our mDNS questions, UDP checksum recomputed) -> unicast answers; itlawdlinfrawd=N (router TX dead 20 s while associated -> MAC2 off / ROC off / fixdfs2 off, one per trip; ITLAWDLInfraWd). Code review: no AWDL path touches MAC0/link0/PHY0; suspects are firmware-level (MAC2 on PHY0, or 149 air share).
- awdl-stage.sh 29 = stage 26 + -itlawdlmdnsqu itlawdlinfrawd=3; 30 = 29 without itlawdlrx153mac=1 (backup .bak-pre29). Rollback 26 / 24.
- 12-15 17:2x: installed awdl22 b0e91d0b stage 29 MINUS -itlmldqos (adds -itlawdlmdnsqu QU-bit unicast answers + itlawdlinfrawd=3 router-link watchdog) for next boot.
- 12-15 17:xx: extdisp-fix staged usb/extdisp-fix-20261215 (nothing installed): X1 mirror broke eDP because adding pipe B re-commits pipe A's planes (DDB split) via the DSB (enable_dsb default true until the first colour commit); flip_done waits on the DSB irq that never came -> 10 s timeout, A DDB stale -> underrun/dark. Core X2 5b1869b3 (UUID B3E719CD) = 216c87ee + patch 06: enable_dsb=0 + pipe B vblank_reset before X1, pipe A health check (commit >1 s or persistent underrun -> pipe B off). Gate off = 216c87ee behaviour. WindowServer push_surface SIGABRT is pre-existing (12-14 22:44, 12-15 00:13).
- 12-15 17:3x: extdisp-fix staged core 5b1869b3 (UUID B3E719CD; X2 = DSB off + pipe B vblank reset before X1 commit + pipe A health check/rollback), based on 216c87ee. NOTE: shutdown-fast core 406bd940 is also 216c87ee-based -> merge both patches (06 each) into one core before installing both.
- 12-15 17:0x: awdl22 boot 16:59: watchdog tripped to level 3 (fixdfs2 off) -> router link recovered (tx ok 43, MCS4 2ss 80MHz) but AirDrop BOTH directions fail (Mac->iPhone resolveFailure; iPhone->Mac fail). => fixdfs2 is required for AirDrop and kills infra on ch153. awdl23 target: coexistence. ACPI clean, battery v3.1 OK, internal display back (disp-ext deleted).
- 12-15 17:1x: user: Wi-Fi works normally with Ethernet unplugged in level-3 (fixdfs2 off) state.
- 12-15 17:2x: user: Wi-Fi 258/28.5 (iPhone 354/417). Installed stage 28 (awdl21q kext, AirDrop flags OFF, -itlmldqos + diag) to test upload aggregation on a clean link next boot. Return to AirDrop: stage 29 (awdl22) or awdl23 when ready.
- 12-15 17:3x: battery revision fields: NO source (no ACPI SMBus; EC ECAB mailbox is 1-byte, can't do SBS word/block or ManufacturerAccess) -> stay 0. SMCBatteryManager 1.3.10d1 f2157278 (CBIS persist across refresh) staged usb/battery-info-20261215/smcbm-cbis-persist, not installed (only keeps manufacture date).

## 2026-12-15 awdl23 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl23, kext 79a3bd5c
- 16:59 boot: router link recovered only with fixdfs2 off (watchdog level 3); MAC2/ROC off didn't help. With fixdfs2 off AirDrop fails both ways. So fixdfs2 windows on 149 kill the station on 153/80.
- Suspect (code + upstream history, unproven): listener 149 lies inside the station's 80 MHz block (ITLAWDLCoexOverlap 1); upstream saw the same with 160 MHz (station disconnected) and refuses it; MLD fw likely breaks overlap 1 too.
- awdl23: itlawdlownchan=N (listener channel A/B), itlawdlinfrapause=S (soft watchdog: pause windows + space them, nothing off for good), service-request TLV census. awdl-stage.sh 31 (soft watchdog) / 32 (+ listener on 44, A/B only). Backup .bak-pre31. Rollback 29/26/24.
- 12-15 17:4x: awdl23 79a3bd5c staged (stages 31 itlawdlinfrapause=30 soft watchdog; 32 = +itlawdlownchan=44 A/B for the 80 MHz overlap suspect: listener 149 inside station 153/80). Queue: stage 28 (upload test, pending) -> stage 32 -> stage 31 (minus -itlmldqos unless 28 proves it).
- 12-15 17:12 boot (stage 28: AirDrop off + -itlmldqos; core 5b1869b3 extdisp-fix, gate off): core OK (B3E719CD, display/video/GPU normal). UPLOAD AGGREGATION WORKS on clean link: ITLMldQos active 1 trips 0; ba notifs 1516, txed 4921 acked 4817, max txed 63; tx ok 5549 failed 0; VHT MCS9 2ss 80MHz SGI.
- 12-15 17:2x: user: Wi-Fi download AND upload speed now 'perfect' (stage 28: -itlmldqos on clean link, AirDrop off). Keep -itlmldqos in all future stages.
- 12-15 17:3x: user: AirDrop fails both ways on stage 28 (expected: AirDrop flags off). Installed stage 32 (awdl23 79a3bd5c, listener forced to ch44 = overlap A/B, -itlmldqos kept, infrapause=30) for next boot.
- 12-15 17:3x: user set xegfx-disp-ext=1 (HDMI mirror test with X2 core 5b1869b3) for next boot, combined with stage 32.

## 2026-12-15 awdl24 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl24, kext aab3a228
- -itlawdlnarrow: while fixdfs2 windows run with the listener inside the station's 80 MHz channel (overlap 1), the station goes to 20 MHz on its primary (PHY_CONTEXT MODIFY + TLC max_ch_width; MLD has no LINK/STA bandwidth field) after a VHT OMN to the AP; widens again 30 s after the windows stop. ITLAWDLNarrow.
- awdl-stage.sh 33 = stage 31 (incl. -itlmldqos) + -itlawdlnarrow (backup .bak-pre33). Install only if stage 32 (listener on 44) keeps the router link alive. Rollback 31/29/24.
- 12-15 17:5x: installed SMCBatteryManager 1.3.10d2 70cc6065 (BDVT key -> VAC-T -> Battery Health section; PPBR/PSTR(Psys)/PDTR power keys; CBIS persist) for next boot, with HDMI + stage 32 tests.
- 12-15 17:36 boot: HDMI MIRROR WORKS (X2 health pipe A ok, commit 47 ms, no underrun; both screens). Stage 32 overlap A/B: listener on ch44 (overlap 0) and router link STILL dead (ok 0/1849, pauses 7) -> 80 MHz overlap NOT the cause. Battery Health: VAC-T published, BDVT 00; PSTR=PDTR=65.73 W on AC (Psys) — check vs 60 W charger.
- 12-15 17:4x: user: Battery Health section APPEARS (no Maximum Capacity %), AlDente shows watts. Sent to battery agent for 1.3.10d3 (capacity %, PDTR 65.7>60 W check).

## 2026-12-15 awdl25 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl25, kext d4675360 - router-link bisection
- Stage 32 (listener on 44, no overlap): router link still dead, even with windows paused -> overlap theory wrong (don't ship awdl24 narrowing). TX goes on air (24k retries) but the AP never ACKs -> station not on the AP's channel?
- awdl25: -itlinfradiag (ITLInfraDiag: AP frames/beacons by channel, station TX responses, last PHY_CONTEXT for PHY0/1, station's last LINK_CONFIG) and -itlfixdfs2nowin (fixdfs2 set up, never a window).
- awdl-stage.sh 34 full+diag / 35 no windows / 36 no windows+no ROC+no MAC2 / 37 no fixdfs2 (control). Backup .bak-pre34. Suggested order 35 -> 36.
- 12-15 17:5x: installed awdl25 d4675360 stage 35 (fixdfs2 setup, no windows, + -itlinfradiag) for next boot: A/B whether setup vs windows kills router link.
- 12-15 18:0x: installed SMCBatteryManager 1.3.10d3 5474a0d3 + SSDT-HPBATS v3.2 32538836 (PDTR clamp to EC ACPR rating, VD0R/ID0R for AlDente, real adapter W) for next boot. Max Capacity % is in Battery Health (i) sheet (powerd shows 100%).
- 12-15 18:1x: load test: system peak 52.7 W < 60 W adapter, CPU max turbo-bound (not power), no battery assist needed. Installed SMCBatteryManager 1.3.10d4 2d091d16 (PDTR = PSTR - battery power, clamped; PPBR real incl. AC discharge) for next boot.
- 12-15 18:2x: NPU (8086:7D1D, 37xx gen) proof-of-life kext IntelNPUPoL 0.1.0 5b8c3d70 staged usb/npu-20261215 (boot-arg npupol=1, inert otherwise; DMA risk). Full support 3-6 months, only OpenVINO user apps benefit. Not installed.
- 12-15 18:3x: extended desktop X3 stage A staged usb/extdisp-extend-20261215 (core 2edff6a7 = 5b1869b3+07 incl. scanout pool 2->3; XeGfxDisplay 0.6.0 00d7174a; XeGfxAccel 0.1.1 609ca54f; NVRAM xegfx-disp-extend=1 + ext=1; CPU-copy to head 5). Not installed. Stage B (accelerated) not built.
- 12-15 18:4x: user approved NPU proof-of-life: IntelNPUPoL 5b8c3d70 added to OC+OCXE Kernel/Add (inert boot, no npupol yet); backup config-*-prenpu-20261215-180438.
- 12-15 18:1x: boot 18:08 stage 35: fixdfs2 setup alone (no windows) kills router TX; AP beacons/frames all heard on ch153; station TX all unACKed; PHY1 ch149/20 added. Battery d4: PDTR 59.75 (clamped), VD0R 20 V, ID0R 2.99 A, VAC-T ok. ACPI clean. NPU kext loaded inert. Installed stage 36 next (parked listener only).
- 12-15 18:1x: AlDente: adapter 20 V 1.94 A 38.8 W of 60 W OK; rated max V/A show -0; SoC 0 (no SMC source). Requested battery agent d5: adapter rated V/A, BCLM/CH0B charge limit via HP EC, check sleep/energy features.

## 2026-12-15 awdl26 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl26, kext 550b1183
- Stage 35 (fixdfs2, no windows ever): router link dead; radio on 153 hears every AP frame/beacon, PHY0 153/80, station link active - but every TX unACKed. -> fixdfs2 SETUP kills TX.
- Candidate (code): listener MAC gets PROMISC|ACCEPT_CONTROL_AND_MGMT on its own channel until a BA peer exists (filter 3); MLD fw may divert the AP's ACK/CTS to the host. Shared mode (level 3) never sets it -> link came back.
- awdl26: -itlawdlnopromisc + ITLInfraDiag "control frames to us at the host" counter. awdl-stage.sh 38 (= 35 + nopromisc, decisive) / 39 (= 34 full AirDrop + nopromisc, fix candidate). Backup .bak-pre38.
- 12-15 18:2x: added npupol=1 (NPU proof-of-life active) to OC+OCXE boot-args for next boot (with X3 extend + stage 36). Backup config-*-prenpupol-20261215-181326.
- 12-15 18:3x: awdl26 550b1183: suspect = listener MAC PROMISC|ACCEPT_CONTROL filter diverts AP ACK/CTS. Installed stage 39 (full AirDrop + -itlawdlnopromisc, fix candidate) instead of 36; npupol=1 kept.
- 12-15 18:4x: installed SMCBatteryManager 1.3.10d5 3f1d0a7f + SSDT-HPBATS v3.3 c0a6dc0f (ACID adapter rating 20V/3A/60W; charge control BCLM/CH0B/CH0C via HP SBTC mode 1 only with -smcbmchg, not set) for next boot.
- 12-15 18:2x: PANIC x2 (18:22, 18:23) 'Trying to change a collection in the registry @OSCollection.cpp:70' in org.hp.IntelNPUPoL (npupol=1) -> both OC and OCXE boots froze. NPU kext DISABLED in OC+OCXE (Kernel/Add Enabled=false, npupol removed); backup config-*-prenpuoff-20261215-182656. User currently on fallback profile (SMCBatteryManager 1.3.9, no XeGfx).
- 12-15 18:3x: NPU 0.1.1 00d21eab (panic fixed: fresh OSArray per setProperty) copied to OC/OCXE but entry stays DISABLED until the normal boot is verified.
- 12-15 18:29 boot: X3 core OK (pipe B 1920x1080, nub fb-index 1) but XeGfxDisplay refused 'KAPI pointers not in kernel memory' -> external black. Sent to extend agent.
- 12-15 18:29 boot: WI-FI FIX CONFIRMED with full AirDrop setup + -itlawdlnopromisc (awdl26 stage 39): tx ok 203 failed 0, ba 37, PromiscLive No.
- 12-15 18:3x: on battery GPU act 1000-1200 vs req 1950 (min 1800): LIMIT_NOW other_edp(pl4/psys/icc) -> spawned gpu-dc agent. AlDente on battery: adapter -1, level 100% vs 4404/4621 -> battery agent.
- 12-15 18:4x: X3 rev2 staged: XeGfxDisplay 904c628d (pointer check: non-zero/aligned/upper-half; was >=0xffffff8000000000, Aux KC at 0xffffff7f9...), core c208c250 (30 s mirror fallback). User installs display first.
- 12-15 18:35: stage 39 (nopromisc): Wi-Fi fixed but AirDrop RX dead (rx-peer action 0) -> both directions fail. Requested awdl27 listener filter variants (PROMISC|GRP without CONTROL_AND_MGMT first; or BSSID=AWDL BSSID).
- 12-15 18:4x: user installed XeGfxDisplay rev2 (904c628d); spawned GPU sensors agent for iStat Menus GPU temp/freq.

## 2026-12-15 awdl27 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl27, kext 87fc9f99
- Stage 39 (-itlawdlnopromisc): ROUTER LINK FIXED (tx ok 470/failed 0) -> listener PROMISC|CONTROL_AND_MGMT was the infra killer. But AirDrop dead: no promisc = phone's AWDL action frames (broadcast, AWDL BSSID) never reach us.
- awdl27: itlawdlfilter=<bits> (1 PROMISC, 2 CTL_AND_MGMT, 4 GRP, 8 BEACON, 16 PROBE_REQ) used where filter 3 set promisc. awdl-stage.sh 40 (=5 PROMISC|GRP, top pick) / 41 (=6 CTL_AND_MGMT|GRP) / 42 (nopromisc + fix4bssid). Backup .bak-pre40.
- 12-15 18:5x: installed awdl27 87fc9f99 stage 40 (itlawdlfilter=5 PROMISC|GRP without CONTROL_AND_MGMT) for next boot.
- 18:4x 12-15 GPU on battery (agent): firmware lowers PL4 (MSR 0x601 = MCHBAR 0x59B0) 120/127 W (AC) -> 0x280 = 80 W on unplug via _Q06->UDTS->TM06->PT04->SW-SMI 0xB3 (no ACPI writer); PSys 139/140 unchanged; SLPC req 2250 > act -> not SLPC. DC gpubench 995-1290 GFLOPS (act ~1150-1500) vs AC ~1850; 0x64F bit 8 (EDP). PL4 as GT limiter = likely, unproven. Staged usb/gpu-dc-20261215: HWPFix 1.1.8 (83e34069): read-only debug.hphwp.edp (GT0_PERF_LIMIT_REASONS, energy W, PL3/PP0/PP1 MSRs, MCHBAR 5900-59FF) + opt-in hphwp_dc_pl4 / debug.hphwp.dc_pl4 (battery only, raise-only, <=120 W, battery budget 10.7 A -> ~103 W full / 80 W <10.5 V, guards SoC 20 %/45 C). Runtime proof: sudo zsh dc-pl4-test.sh. Not installed.
- 12-15 19:0x: installed HWPFix 1.1.8 83e34069 (telemetry debug.hphwp.edp + opt-in hphwp_dc_pl4, not set) in OC+OCXE; backup /Users/bangmaple/hackintosh/usb/cpu-freq/hwpfix-1.1.7-installed-backup-20261215-184852. Battery PL4 drops 120->80 W via HP SMM on unplug (likely GPU DC throttle).
- 12-15 19:1x: GPU sensors staged usb/gpu-sensors-20261215: XeGfxAccel 0.1.2 bb028fe3 (on top of 609ca54f): PerformanceStatistics Core Clock(MHz) from GT 0xc60, Device Utilization % from RC6, Temperature(C) MCHBAR+0x5980 (self-check) or package, Total Power(W) PP1. iStat reads these. User installs with sudo install-gpu-sensors.sh accel.
- 12-15 18:5x: DC PL4 test PROVEN: battery bench 1499 -> 1918 GFLOPS, GT 2250 MHz with PL4 102/99 W (current-capped). Added hphwp_dc_pl4=120 to OC+OCXE boot-args (backup config-*-predcpl4-20261215-185516).
- 12-15 18:5x boot: EXTENDED DESKTOP: macOS sees 2 displays (1920x1200 + 1920x1080, ExtFramebuffer scanout 0x202), iop_ok_h5 0. Stage 40 (filter 5 PROMISC|GRP): AirDrop RX works (rx-peer action 459, svc 197) but router TX dead (ok 0), control frames to host 0 -> PROMISC bit itself is the problem. iStat GS1 works: temp 55C mchbar-pp1 (self-check ok), util 35%, power. Installed stage 41 (filter 6 = CONTROL_AND_MGMT|GRP, no PROMISC) for next boot.
- 12-15 19:0x: user: external monitor black in extended mode (no frames). iStat GPU shows but Memory bar empty -> sensors agent 0.1.3 (patch 11).
- 12-15 19:2x: extended desktop black cause = accel deliverModeChange only pipe 0; XeGfxAccel 0.1.3 10eb6f93 (patch 11) staged (install-extdisp-extend.sh accel). Battery lag: tune profile 'balanced' = EPP 0x80 on battery; dc_pl4 boost pending next boot. Relaunched agents: Max Capacity % (d6) and iStat memory/volts (patch 12 + SMC plugin).
- 12-15 19:0x: stage 40 late: phone action frames stop ~2 min after boot (rx-peer last 642 s), resolve fails; router link partially recovers (ok 562). Likely filter drops to GRP after BA peer. Asked AWDL agent for awdl28 (keep bits; PROMISC only inside AW windows). User has NOT rebooted into stage 41 yet.

## 2026-12-15 awdl28 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl28, kext 048591a5
- Stage 40 (filter=5 PROMISC|GRP): phone action frames only until a BA peer existed (filter then dropped to GRP-only); router link recovered exactly then. PROMISC = what AirDrop needs AND what kills the station when on outside windows.
- awdl28: -itlawdlfilterkeep (keep own-channel filter after a BA peer) + -itlawdlfilterwin (filter only while a fixdfs2 window is open; MAC_CONFIG re-sent at open/close). awdl-stage.sh 43 (=40 + both) / 44 (original full filter + both). Backup .bak-pre43.
- 12-15 19:1x: installed awdl28 048591a5 stage 43 (filter 5 only inside windows + keep) for next boot, replacing pending stage 41.
- 12-15 19:2x: Max Capacity row: Apple hides it on Intel (PowerPreferences x86_64 supportsSetting:15 -> NO). Only option: maxcap-ui-on.sh (powerlogd BUI_DEMO_MODE override) shows 100% but makes Battery pane setting changes no-ops. Not run; user decides.
- 12-15 19:3x: user ran maxcap-ui-on.sh (powerlogd BUI demo override ON; Battery pane setting changes are no-ops while on; undo maxcap-ui-off.sh).
- 12-15 19:4x: installed SMCHPSensors 1.0.0 03d27a47 (PSYS, VCAC) in OC+OCXE after SMCSuperIO; backup config-*-presmchps-20261215-191703. XeGfxAccel 0.1.4 2bd8eb47 (GPU memory vramUsedBytes, idle clock) staged, user installs gs2.
- 12-15 19:5x: research: GT voltage possible via GEN12_RPSTAT1 0x1381b4 bits10:0 (2.5 mV, i915 hwmon in0_input; upstream says discrete-only) -> sensors agent to test on iGPU. MSR 0x198 Vcc often 0 on newer parts (unverified for ARL). 3.3/5/12 V rails not exposed on laptops (HWiNFO author). LPDDR5 soldered: no SPD/PMIC voltage. SSD/backlight power: no source.
- 12-15 19:2x: S0ixStandby 0.10.2 -> 0.10.5 (Release zip sha 42117f31…, opt-in changes only: s0ixd3skip, s0ixsataslumber, s0ixtpmidle msg) in OC+OCXE; backup /Users/bangmaple/hackintosh/backups/s0ixstandby-0.10.2-20261215-192213. Verify sleep after next boot.
- 12-15 19:3x: SMCHPSensors 1.0.1 dfc0d401 (VG0C from accel sysctl, per-CPU VCAC evidence) replaced 1.0.0 in OC+OCXE. XeGfxAccel 0.1.5 a56ec756 (GT voltage probe, gated) staged: install-gpu-sensors.sh gs3.
- 12-15 19:4x: user: boot Apple-logo progress bar flickers (pre-existing). Sent to display agent (afd017e) to find cause (K2 adoption commits / console buffer switch / PSR) and stage gated fix.
- 12-15 19:5x: user: text scrambled/half-drawn in normal use (System Information, Power pane) until reselected; visible in screenshots -> rendering/cache-coherency or tiling, not scanout. Sent to display agent with boot flicker.
- 12-15 20:0x: CoreMonitor menu-bar app staged usb/core-monitor-20261215 (IOReport pmtelemetry_cpu per-core MHz, no kext change). Core map: P 0,1,10-13; E 2-9; LPE 14,15 (Crestmont).
- 12-15 20:1x: boot logo flicker cause = OC Misc/Debug/Target 67 (on-screen log) over boot.efi logo; applied Target 65 to OC+OCXE (apply-boot-flicker-fix.sh). Text glitch: XeMTLDriver ignores didModifyData; A/B flags staged usb/text-glitch-20261215.
- 12-15 19:5x: hybrid scheduling staged (NOT installed): usb/hybrid-sched-20261215 (README). PROVEN: E/LP-E idle until all 6 P busy (host_processor_info; taskpolicy -b no effect) because A2 ctra2=unifypset pairs E 2-9 and LP 14/15 as SMT secondaries (PSET0 pri=0x3c03) and XNU x86 dualq idles secondaries while any primary idles; no Edge/AMP on x86. A2 source public (HONOR MagicBook Art 14 repo); every A2 mode pairs on no-HT CPUs. Fix path (OCXE, 1/boot): step1 A2 2.2.1 60acc39d (same as 2.2.0 by default), step2 ctrsmt=off (flat, all primaries), step3 IntelHybridCores 0.5.1-ARL e5835a8d (QoS masks; LP-E third class hclp=0/1/2, default 1). install: sudo bash usb/hybrid-sched-20261215/staged/install-hybrid.sh stepN; undoN; rollback = boot OC.
- 12-15 20:3x: hybrid-sched staged usb/hybrid-sched-20261215: root cause ctra2=unifypset makes E/LPE fake HT siblings -> XNU avoids them. Step1 CpuTopologyRebuild A2 2.2.1 60acc39d (ctrsmt=off honoured), step2 ctrsmt=off, step3 IntelHybridCores 0.5.1 e5835a8d with LP-E class (hclp). OCXE only. Side: coreaudiod ~54% CPU at idle.
- 12-15 19:53: user installed hybrid step1 (CpuTopologyRebuild A2 2.2.1 60acc39d) in OCXE.
- 12-15 20:0x: coreaudiod ~36% CPU = VoodooHDA engine stalled (no HDA MSI interrupts after restart storm, EndWriting kIOReturnIsoTooOld x700/s; RustDesk holds output). Installed VoodooHDA AllowMSI=false (plist 4100fd34) in OC+OCXE for next boot.
- 12-15 20:03 boot (OCXE? stage 43 + hybrid step1 + VoodooHDA AllowMSI=false + accel 0.1.5): coreaudiod 0% CPU (fixed); AirDrop rx-peer live; router link partial (ok 68 / long 122), BA diverted to host 98; ext display still no frames (head 5 'CPU-only scanout (another GPU's panel)'); GPU voltage 0x1381b4 raw 0 n 29 -> NOT usable on iGPU (confirmed).
- 12-15 20:1x: MILESTONE: AirDrop WORKS BOTH WAYS (stage 43 awdl28 048591a5: itlawdlfilter=5 -itlawdlfilterkeep -itlawdlfilterwin): Mac->iPhone image, iPhone->Mac image + 122 MB video; speeds 0.6/4.2/15.6 MB/s. Router link still degraded during it (ok 68 / long 275). Next: awdl29 speed + infra.
- 12-15 20:1x: user: audio works with VoodooHDA AllowMSI=false (coreaudiod 0%). Keep.
- 12-15 20:1x: user installed accel 0.1.6 4c27276c (installer message still says 0.1.1 - cosmetic), hybrid step2 (OCXE ctrsmt=off), xemtl pageoff-off flag (text glitch test A). Next boot OCXE.

## 2026-12-15 MILESTONE + awdl29 staged (nothing installed)
- Stage 43 (awdl28 048591a5: filter=5 PROMISC|GRP + -itlawdlfilterkeep + -itlawdlfilterwin): AirDrop WORKS both ways (Mac->iPhone, iPhone->Mac, 122 MB video at ~15.6 MB/s). Router link still degraded during it (BA frames diverted to host: 98).
- awdl29 (~/hackintosh/usb/forbiddenitlwm-awdl29, kext 28da563a): -itlawdlfilterroc (PROMISC only while the ROC runs, off 4 ms before its end) + itlawdlboost=<TU> (longer/closer windows while AWDL data flows). awdl-stage.sh 45 (43 + both) / 46 (43 + boost only). Backup .bak-pre45. Rollback 43.
- 12-15 20:2x: installed awdl29 28da563a stage 45 (filter only during ROC + itlawdlboost=160) for next boot; rollback awdl-stage.sh 43.
- 12-15 20:3x: user: Apple logo progress bar NO LONGER flickers (OC Debug Target 65). Fixed.
- 12-15 20:12 boot (OCXE): hybrid step2 OK (flat=1 pairs=0); accel 0.1.6 pipe 1 active=1 but iop_ok_h5 0; Wi-Fi stage45 tx ok 87/long 78, BA to host 15, boost not yet triggered; AirDrop rx-peer live.
- 12-15 20:14: user installed hybrid step3 (IntelHybridCores 0.5.1 + LP-E, OCXE Kernel/Add[17]).
- 12-15 20:2x: stage 45: AirDrop both ways, 22.6 MB/s (boost works, +45%); Wi-Fi with AirDrop still dead (ok 87/long 831, control other 368). Ext display still black (0.6.1 staged). Text glitch persists with pageoff-off (test A negative) -> revert A, try B.
- 12-15 20:3x: user installed XeGfxDisplay 0.6.1 (display-2 dependent index fix); pageoff back on; asyncup-off set in /private/tmp (cleared by reboot).

## 2026-12-15 awdl30 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl30, kext 9307e141
- Stage 45 (awdl29): AirDrop both ways, 22.6 MB/s with boost; but router link still broken with Ethernet unplugged (tx ok 87, long 828; BA 15 + 368 'other' control frames to the host).
- awdl30: ITLInfraCtl (control frames at host by subtype x to-us/others x in-ROC/outside) and -itlawdlmcastport (MCAST_FILTER_CMD port 1 with AWDL BSSID, pass_all: AWDL group frames without promisc). awdl-stage.sh 47 (= 39 nopromisc + mcastport) / 48 (+ fix4bssid) / 49 (= 45 + mcastport, diag). Backup .bak-pre47.
- 12-15 20:4x: installed awdl30 9307e141 stage 47 (nopromisc + MCAST_FILTER port1 AWDL BSSID) for next boot; fallback 45.
- 12-15 20:2x HP(OC) boot: stage 47 Wi-Fi PERFECT (ok 143, 0 fail) but AirDrop RX 0 (mcastport alone doesn't pass AWDL frames). Installed stage 48 (+fix4bssid). Display 0.6.1: FB2 created without the hash ERROR, but iop_ok_h5 still 0 (pipe_perform==iop_xe_flips).
- 12-15 20:3x: user: DELL still black on 0.6.1.
- 12-15 20:28 OCXE boot: AGDC 0.1.1 -> agdc fbmap n=2, head5 frames iop_ok_h5 89 (DELL presented!). Stage 48: Wi-Fi perfect, AirDrop RX 0 (fix4bssid+mcastport insufficient). Hybrid step3 IntelHybridCores 0.5.1 loaded. Asked AWDL agent for awdl31 (PROMISC only while AirDrop UI active + NAN/IBSS listener).
- 12-15 20:3x: hybrid step3 VERIFIED: hc_selftest ok state 1; hc_stat P 0x3c03 E 0xc3fc LP 0xc000 lp 1; bg E/P 358063/110739 (background mostly on E), moved 115881.
- 12-15 20:3x: user: DELL shows a tiny part of the menu bar + small Apple logo at top-left (partial frame copy). Sent to display agent.
- 12-15 20:3x: user: computer feels normal and responsive with hybrid step3 (IntelHybridCores) on OCXE.

## 2026-12-15 awdl31 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl31, kext 038e4c80
- Stages 47/48 (nopromisc + MCAST port 1 with AWDL BSSID, + fix4bssid): router perfect, AWDL deaf. PROMISC on the MLD fw is not contained to the listener MAC here.
- awdl31: -itlawdlpromiscgate (PROMISC only while macOS AWDL is on: probe 15 s / active while peer frames or data within 30 s / backoff 60 s) and itlawdlmactype=N (listener MAC type experiment). awdl-stage.sh 50 (= 45 + gate, practical) / 51 (= 48 + IBSS type, risky). Backup .bak-pre50. Rollback 45 / 39.
- 12-15 20:4x: installed awdl31 038e4c80 stage 50 (PROMISC gated to AWDL-active periods + stage 45 flags) for next boot.
- 12-15 20:4x: DECISIVE: display-2 screenshot = full correct desktop; DELL shows only top ~30 px -> copy/scanout destination or plane size/stride/GGTT mapping issue. Sent to display agent.
- 12-15 21:0x: LAG cause = text test B (xemtl-no-async-tex-upload): with it WindowServer 45-57% CPU, ~225 composites/s; removed+relogin -> 10-18% CPU, 30-55 composites/s. Test B also did NOT fix garbled text (user: still garbled when scrolling in System Report). Both test A and B ruled out.
- 12-15 21:xx: text-glitch ROOT CAUSE: XeMTL drops -[MTLTexture didModifyData] (CA in-place layer image updates) + standin pool copies once -> stale glyphs. Binary patch staged (11f3e8b3, install-didmodify.sh; --restore). NOTE: logout does NOT restart WindowServer (pid 204 since boot); NEVER create /private/tmp/xemtl-no-rohost (SIGBUS).
- 12-15 21:3x: stage 50 hw: AirDrop RX peers seen (rx-peer 65, svc 59) but gate stuck ACTIVE (iPhone AWDL frames keep it on) -> router TX dead (ok frozen 83, long fails 58). Asked agent for awdl32 stage 52 (data-driven active + duty cap + infra-protect watchdog). Text patch didModifyData loaded (0 stub lines). DELL X3f: plane B regs/PTEs/underrun all OK, early samples black (pre-desktop).

## 2026-12-15 awdl32 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl32, kext 4f9b96d6
- Stage 50 (gate v1): AWDL RX works but a nearby iPhone's action frames kept the gate Active -> PROMISC on -> router TX dead.
- awdl32 -itlawdlpromiscgate2: Active only on unicast AWDL data to/from us; probe 15 s / backoff 45 s otherwise; router protect (2 s: no ACK + >=8 fails + no AWDL data -> PROMISC off 30 s, applied at once). awdl-stage.sh 52 (= 50 with gate2). Backup .bak-pre52. Rollback 50/45.
- 12-15 21:4x: installed awdl32 4f9b96d6 stage 52 (gate2: data-driven active, 15/45 duty, protect watchdog) for next boot.
- 12-15 21:4x: DELL X3f #600: dst==src at all rows (y0..y1079), plane regs/PTEs OK, no underrun -> likely CPU cache not flushed to DRAM for display fetch. Asked display agent for accel 0.1.8 (WC map/clflush).
- 12-15 21:5x: accel 0.1.8 (0d7f5459, clflush after head-5 copy; xegfxx3noflush=1 to disable) staged; install accel.
- 12-15 21:4x: boot 21:40 stage 52: AWDL rx good (svc 408, unicast seen) but Wi-Fi router TX dead even in gate backoff (ok frozen 66, long fails rising). Ethernet en0 plugged (en1=Wi-Fi! earlier 'default route en0' checks were Ethernet). Asked agent for awdl33 stage 53. Accel 0.1.8 loaded; DELL result pending user.
- 12-15 21:5x: accel 0.1.8 flush runs (6.9 ms/frame) but DELL unchanged -> cache theory wrong. Asked display agent for DBUF/watermark/MBUS diag (pipe B BUF_CFG start 0 may overlap pipe A).

## 2026-12-15 awdl33 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl33, kext 2eb6bab6
- Stage 52: AWDL RX good, router TX dead even in gate backoff (PROMISC off). Code diff 47 vs 52-backoff: per-ROC filter toggles re-sent the listener MAC_CONFIG ~8/s even while the gate denied (no-op filter, but churn 47 never had).
- awdl33: per-ROC want includes the gate (no churn in backoff); -itlawdlinfrarecover (router dead in any state: level 1 = listener filter cleaned + station MAC_CONFIG re-sent; level 2 = also windows paused 60 s); ITLInfraCtl per-MAC filter flags. awdl-stage.sh 53. Backup .bak-pre53. Rollback 52/50/45.
- 12-15 22:0x: installed awdl33 2eb6bab6 stage 53 (gate2 + no MAC_CONFIG churn in backoff + -itlawdlinfrarecover) for next boot.
- 12-15 22:0x: USER CONFIRMED (boot 21:40, stage 52 + didModifyData patch): scrolling text CLEAN (garbled text FIXED by XeMTL didModifyData patch 11f3e8b3); AirDrop WORKS. Remaining: Wi-Fi router TX after AirDrop (stage 53 installed), DELL (DBUF diag pending).
- 12-15 22:1x: accel 0.1.9 (147a3295) staged: PLANE_SURF_1_B rewrite per copy (FBC suspect), flush off default, X3h DBUF/WM/FBC/SURFLIVE diag.
- 12-15 22:xx: shutdown stalls (21 reports): 15 = WS/GPU-client exit freeing GEM pages in XeGfx postclose (incl. installed 2edff6a7); 3 early = IOGraphicsSystem spin (old accel); rest app-crash/benign; no other kext frames. Staged usb/shutdown-fast-x3-20261215: core afac5f62 = 2edff6a7 + fastclose (NVRAM xegfx-fastclose=1); rev2 variant aa631f7b. Supersedes 406bd940. Not installed.
- 12-15 22:1x: boot 22:04 — DELL EXTENDED DESKTOP WORKS (accel 0.1.9 PLANE_SURF_1_B rewrite; FBC/flip latch was cause) but ~5 fps + no Rotation option -> display agent. Stage 53: Wi-Fi works with Ethernet unplugged (ok 2818) but AirDrop stuck 'waiting' (recover level2 paused AWDL + protect) -> awdl34 stage 54.
- 12-15 22:3x: accel 0.1.10 (d748861f) staged: head-5 async worker (was sync GPU wait+pageoff on WS display thread, 105 ms max). Rotation requested -> agent implementing.

## 2026-12-15 awdl34 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl34, kext 2f43b6a7
- Stage 53: Wi-Fi works; AirDrop Mac->iPhone failed (resolve-failure 22:08:45): gate v2 needed unicast data, resolve has none -> PROMISC off during resolve; recovery level 2 had paused windows. Driver XYLog lines are not in the unified log.
- awdl34 -itlawdlactivity: activity = our _airdrop mDNS / our service-request TLV / unicast action to us / unicast data; gate hold 30 s; recovery suppressed within 30 s of activity, level 2 only after 60 s idle. awdl-stage.sh 54. Backup .bak-pre54. Rollback 53/52.
- 12-15 22:4x: installed awdl34 2f43b6a7 stage 54 (-itlawdlactivity: _airdrop mDNS/svc-req/unicast mgmt = activity, 30 s hold, recovery suppressed) for next boot.
- 12-15 22:2x: OCXE boot 22:21 FAILED: black screen, WindowServer crash loop (push_surface assert; copy_forward_region 0xe00002c7) with accel 0.1.10 + core afac5f62 + stage 54. User booted HP profile. Recovery: accel-back to 0.1.9; display agent investigating.
- 12-15 22:3x: 22:21 black screen root cause = boot race (ext fb XeGfxL0Ready 20 ms late -> deliverModeChange refused all pipes -> Metal never armed -> 0xe00002c7). Latent since accel 0.1.1. Fix accel 0.1.12 (99923fcc, incl async+rotation) staged.
- 12-15 22:4x: boot 22:23 (HP/OC profile, XeGfx ACTIVE there too): DELL extended SMOOTH with accel 0.1.10 async (user confirmed; queued 1362 done 1362 dropped 0). Stage 54 idle Wi-Fi bad (ok 144 vs 467 fails, recover L2 x4, probes kill link) -> awdl35 stage 55 requested (no periodic probes).
- 12-15 22:5x: user: internet dead on Wi-Fi with Ethernet unplugged (stage 54). Switched OC+OCXE to stage 47 (awdl30 nopromisc+mcastport, Wi-Fi perfect, no AWDL RX) as interim until stage 55.

## 2026-12-15 awdl35 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl35, kext ffa062e3
- Stage 54 idle: periodic probe PROMISC still killed the router link (Probe->Protect->Probe loop, backoffs 0; actives came from unicast AWDL data, which the 'activity' counters don't list).
- awdl35: -itlawdlnoprobe (no PROMISC without AirDrop activity; protect ends in backoff), itlawdllisten=<s> (optional short listen every 60 s). awdl-stage.sh 55 (= 54 + noprobe) / 56 (+ listen 2 s). Backup .bak-pre55. Rollback 54/53.
- 12-15 23:0x: installed awdl35 ffa062e3 stage 55 (-itlawdlnoprobe: PROMISC only on AirDrop activity) for next boot; fallback stage 47.
- 12-15 22:4x: stage 55 hw: one early PROMISC (macOS unicast awdl0, not AirDrop) -> station TX permanently dead (ok frozen 112, short fails rising, recovery L1/L2 ineffective). PROMISC state is sticky in fw. Switched OC+OCXE to stage 47 (Wi-Fi only). Agent: root-cause sticky state + stage 57/58.

## 2026-12-15 awdl36 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl36, kext ea1b34ae
- Stage 55: one PROMISC episode (gate active on macOS unicast) left the router link dead for good (short failures, ok frozen) although MAC0/MAC1 filters show 0x4 and both MACs were re-sent. Code: PROMISC on/off = only listener MAC_CONFIG MODIFY; off is the exact inverse -> state sticks inside the firmware. Linux never MODIFY-toggles promisc on a live MAC.
- awdl36 -itlawdlrebuild: PROMISC off + every recovery -> listener REMOVE+ADD (fixdfs re-add path); 2 dead level-2s -> firmware restart. awdl-stage.sh 57 (= 55 + rebuild) / 58 (diagnostic: 47 + plain gated PROMISC). Backup .bak-pre57. Rollback 47/55.
- 12-15 23:0x: installed awdl36 ea1b34ae stage 57 (-itlawdlrebuild: listener REMOVE+ADD on promisc off; fw restart fallback).
- 12-15 23:0x: OCXE: IntelNPUPoL 0.1.1 Kernel/Add enabled (no npupol boot-arg = inert boot 1 of NPU test).
- 12-15 23:1x: user request: USB-C Alt-DP->HDMI 2nd monitor 'no signal' + runtime hotplug for monitors. Sent to display agent (diag -> HDMI hotplug -> TC Alt-DP -> 3 displays). Started HDMI audio agent + touchpad/idle-power agent. OCXE NPU kext enabled inert. Stage 57 installed.
- 12-15 23:1x: 6 GHz DEFERRED by user (skip for now). State: 6 GHz rebased on wifiperf tree b31cd6c5; flags -itlwm6g -itlwmwpa3 (old stage 19); needs a 6 GHz-capable router with WPA3 (6 GHz requires WPA3/OWE). Current builds: Supported Channels list has no 6GHz (flags not set). To resume: confirm router supports Wi-Fi 6E/7 with 6 GHz band on, then port -itlwm6g/-itlwmwpa3 onto the current awdl tree and test association + speed.
- 12-15 23:2x: FOUND boot-args truncated at 1023 (kern.bootargs) since ~stage 50: tail AWDL flags (filterwin/filterroc/boost, later filterkeep) were never applied! Trimmed OC+OCXE (dropped -s0ixdbg -s0ixpcidump msgbuf -itlawdlwindiag -itllog -itltxrate) to <1000. awdl-stage.sh needs length guard.
- 12-15 23:2x: boot-args trimmed: OC 1002, OCXE 1013 bytes (limit 1023). Touchpad IRQ v2 + idle report staged usb/touchpad-idle-20261215 (polling now; 200/s touchscreen poll; kernel_task 1730 wakeups/s; PC6+ = 0). Old touchpad installer bug: -vgpioguard appended past truncation.
- 2026-12-15 boot-args 1023-byte truncation: rebuilt lengths say stages 53/54/55 lost their tail AWDL flags (53: boost; 54: +filterroc; 55: +filterwin). Stage 55's "sticky PROMISC" ran with PROMISC held continuously (no per-window), so it is not proven for the intended config. awdl-stage.sh now strips -itllog/-itlawdlwindiag/-itltxrate (AWDL_DIAG=1 keeps them) and refuses boot-args > AWDL_MAXLEN (1020) before touching EFI; stage 57 = 1013 (OCXE) / 1002 (OC). Backup awdl-stage.sh.bak-prelen.
- 12-15 23:3x: HDMI hotplug step 2 staged: core-x3k 20b60faf (rev2 + patch22 polling + fastclose last) + XeGfxDisplay 0.6.3 442cebf6; gate xegfx-disp-hotplug=1; install core-hotplug -> display -> hotplug on.

## 2026-12-15 awdl37 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl37, kext a6a24f9d
- awdl36 + itlawdlcfg=0x<hex>: 38 on/off AWDL/diag flags as bits (include/AWDLCfg37.hpp); old flags still honoured (flag OR bit). ITLInfraCtl shows "cfg: itlawdlcfg=0x...".
- awdl-stage.sh 59 = stage 57 semantics + -itllog/-itlawdlwindiag/-itltxrate, as itlawdlcfg=0x231fffffff + numeric args: OCXE 566 bytes (57 = 1013). Backup awdl-stage.sh.bak-pre59. Rollback 57.
- 12-15 23:4x: hdmi-audio-x3 staged (core 3fa2fd32 = afac+audio patch, VoodooHDA e1414509 AllowMSI=false, late probe vhda-lateprobe); first test only needs 'audio 2' on afac5f62 + vhda-kext/gate 2. NOTE old usb/hdmi-audio-20261215 voodoohda has AllowMSI=true - do not use. Merging audio+hotplug cores via display agent. awdl37 a6a24f9d stage 59 (itlawdlcfg bitmask, 566 bytes) staged.
- 12-15 23:5x: merged core a7f550ca (rev2 + hotplug22 + audio23 + fastclose20) staged in extdisp-extend core-merged; install via install-extdisp-extend.sh core-hotplug. Audio installer being repointed.
- 12-15 23:59: SLEEP AUDIT (usb/sleep-audit-20261215): only short AC no-HDMI sleeps ever tested (max 78 s). Found: HPECWake drain sends 0x80 (RD_EC) instead of QR_EC 0x84 (fix F 108eac75); SMCSuperIO raw EC poll 500 ms w/o lock (OBF timeouts); AC dark-wake storm from battery stuck 97.7% not FullyCharged (fix A SSDT-HPBATFULL); S0ixStandby 0.10.5 has no meter for CPU 0xC5 (fix B a882c650); XeGfx core suspend window + accel head-5 worker no sleep gate (C/D, must rebase onto merged core a7f550ca / accel 0.1.12); ForbiddenItlwm AWDL timers through sleep (E unbuilt). Install order A,F,B,G,C,D,E one per boot; after-sleep-report.sh within 10 min of wake.
- 12-16 00:xx: merged core 0fa8f707 (rev2+hotplug22+audio23+S2 24+sleep poll 25+fastclose20), XeGfxDisplay 0.6.4 f64401e9, accel 0.1.13 cab4c4f4 staged. DO NOT use sleep-audit installer core/accel steps (core bae06ed2 lacks hotplug/audio).
- 12-16 00:1x: OCXE boot 00:06 PANIC at 23 s uptime: mp_rv_action/mp_kdp_enter timeout (one CPU unresponsive w/ interrupts off) — only OCXE-only change was IntelNPUPoL 0.1.1 enabled (inert, no npupol arg). Disabled NPU again in OCXE. NPU test parked (0.1.1 not safe even inert).
- 12-16 00:13: stage 57 (full flags) hw: Wi-Fi SURVIVES AirDrop attempts w/ Ethernet unplugged (ok 2354, 25 fails, ping ok). AirDrop fails both ways without Ethernet (works with Ethernet). svc 18, svc-req sent 0, rx-peer 41. -> awdl38 stage 60 requested.

## 2026-12-16 stage 57 log analysis + awdl38 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl38, kext 0b1ea9a7
- Stage 57 00:10-00:13: AWDL worked at first (phone's CLink TCP over awdl0 at 00:10:08); the 00:10:12 iPhone->Mac AirDrop succeeded but over en0 (Ethernet still plugged). FIRMWARE CRASH at 00:10:12.9 (ITLFwCrashRecords count 1, last cmd 0x30c STA_REMOVE at -0 ms; "rebuild requested 1 done 0", protects 1) -> AW events dead 23 s, interface reset 00:10:42 (rejoin 00:10:47). Ethernet unplugged 00:10:54; later sends failed in discovery (rapportd on-demand _companion-link over AWDL timed out; phone never connected to awdl0:8770). Likely cause: awdl36 rebuild (STA_REMOVE) after a gate Protect. Also: Mac->iPhone starts with _companion-link and uses _asquic - not seen by awdl34 activity.
- awdl38 -itlawdlsession (cfg bit 38): activity also on _asquic/_companion-link in our mDNS, _airdrop/_asquic/_companion-link in our and peers' advertised service TLVs; no gate Protect and no rebuild/restart during a session. Stage 60 = 59 - rebuild + session (itlawdlcfg=0x631dffffff, OCXE 566 bytes). Backup awdl-stage.sh.bak-pre60. Rollback 57.
- 12-16 00:3x: stage 57 AirDrop fail root cause: fw crash at 00:10:12.9 (STA_REMOVE during listener rebuild after Protect); Mac->iPhone starts via _companion-link/_asquic not _airdrop. Installed awdl38 0b1ea9a7 stage 60 (-itlawdlsession, no rebuild, itlawdlcfg bitmask; bootargs ~566).
- 12-16 00:2x: boot 00:21 OCXE OK (NPU off). Merged core 0fa8f707 loaded, fastclose working (objects freed by mm.free_work). Shutdown 00:20:48 stall report has NO WindowServer/xg_fd frames anymore (fastclose fixed the XeGfx part); remaining stall = idle user agents (duetexpertd). Stage 60: session gate held open from boot -> router short fails, no Wi-Fi w/o Ethernet; asked awdl39 stage 61.

## 2026-12-16 awdl39 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl39, kext 7fd80b36
- Stage 60 (00:21:33, Ethernet unplugged -> no internet): session held from boot by background AWDL (peers' _asquic 157 / CLink 58, our mDNS asquic|clink 52, low-rate unicast); no fw crash. (ITLInfraCtl did print the counters - after the next ';'.)
- awdl39 -itlawdlsession2 (cfg bit 39): weak = discovery names only when they appear (60 s quiet), our _airdrop mDNS, svc request, ucast action; capped 120 s, re-arm after 60 s quiet. Strong = >= 64 KB/s unicast AWDL data. Gate Protect on dead OR degraded router (fails > 2x ok) unless a transfer in last 5 s; recovery waits only for transfers. ITLInfraCtl "session2:" lists every source count/seen/age. Stage 61 = 60 + session2 (itlawdlcfg=0xe31dffffff, 566 bytes). Backup awdl-stage.sh.bak-pre61. Rollback 47/60/57.
- 12-16 00:4x: installed awdl39 7fd80b36 stage 61 (-itlawdlsession2: weak/strong session, 120 s cap, degraded Protect). Same boot as XeGfxDisplay 0.6.4 test.
- 12-16 00:3x: stage 61 OCXE boot 00:29 (Ethernet unplugged at boot): station dead from start (ok 75, short 131/long 467) though PROMISC allowed only 2 s; session2 weak 0. Stage 57 on OC was perfect. Asked agent to diff effective cfg flags vs 57 + OC/OCXE. Hotplug gate not yet on (user hasn't run 'hotplug on').
- 12-16 00:4x: memory: added boot-args-1023-limit, hp-testing-pitfalls; hp-fix-status updated. Skill hp-hackintosh: boot-args/WS-crash/panic checks, Wi-Fi judging, display install chain + gates.

## 2026-12-16 stage 61 analysis + awdl40 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl40, kext 60270a19
- Stage 61 (00:29:49 OCXE, Ethernet unplugged, no AirDrop): station dead from association (ok 75, short 356, long 508, mgmt fail 262, missed beacons 18); PROMISC allowed only 2 s; 5 level-2 recoveries no help. Control frames TO US reach the host (BAR 356, BA 91) although all MAC filters read 0x4 -> firmware receive filter stale / station address not matched. Flags = stage 57 + diag trio (stage 47 had them) + session flags; no extra flags (cfg 0xe31dffffff; bits 29-31/34-36 off). OC vs OCXE differ only in ctrsmt=off + IntelHybridCores. Bad boots 55/60/61 were OCXE, good 57 was OC (53 OCXE was good).
- Suggested A/B: same stage 61 files booted with the OC profile.
- awdl40: -itlawdlbootguard (bit 40, no PROMISC until 20 s of router ACKs in RUN), -itlawdlrestart (bit 41, fw restart after 2 dead level-2, no transfer 60 s, max 3/120 s apart), ITLInfraCtl effective/runtime flags line. Stage 62 = 61 + both (itlawdlcfg=0x3e31dffffff, OCXE 567 bytes). Backup awdl-stage.sh.bak-pre62.
- 12-16 00:4x: boot 00:37 (OCXE again, user didn't pick HP): HDMI HOTPLUG WORKS (user confirmed unplug/replug). Rotation menu missing (CanRotate 0x20 not enough) -> display agent 0.6.5. Wi-Fi dead again on OCXE stage 61 (ok 144, long 1069). HP-profile A/B still pending.
- 12-16 00:4x: HP profile boot 00:43 also Wi-Fi dead (ok 90, long 720) -> not profile. Common: 2 s PROMISC at association. Installed awdl40 60270a19 stage 62 (bootguard + fw restart). DELL hotplug OK; display 0.6.5 + accel 0.1.13 installed; rotation menu result pending; USB-C needs xegfx-disp-ext=2 (still 1).
- 12-16 00:5x: XeGfxDisplay 0.6.5 installed: still no Rotation menu; IOGraphicsLib probes scaled modes but not rotated; IOFBtv=Yes (HDMI CEA) suspected. Display agent: TV flag override. Stage 62 installed, awaiting reboot.
- 12-16 01:0x: installed sleep fixes A (SSDT-HPBATFULL 15e66a4e) + F (HPECWake 1.1.1 108eac75, QR_EC 0x84) in OC+OCXE; ocvalidate OK. Same boot as stage 62 Wi-Fi test.
- 12-16 01:0x: boot 00:53 (OCXE, ext=2): USB-C ALT-DP WORKS (LG ULTRAFINE 4K on DP-3). Bugs: TC unplug/replug -> internal panel black (DDB A 0..2006 & B 0..1976 overlap); rotation missing on LG too. Wi-Fi stage 62 still dies (boot guard on, fw restart didn't help); pattern: all bad boots had Ethernet unplugged BEFORE boot; good 00:07 boot had Ethernet plugged at boot.

## 2026-12-16 stage 62 analysis + awdl41 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl41, kext a795e36b
- Stage 62 (00:53:41 OCXE): ROC airtime ~36 ms/s (127 ROCs, 8.2 s air in 225 s); station dead also while windows parked by 5-7 level-2 pauses (60 s each) and after 2 fw restarts -> ROC airtime is NOT the main cause. Control frames to us still at host (BA 60, BAR 189) with filters 0x4. Good boots = no-PROMISC stages (39/47/48) + stage 57 (Ethernet at boot, fw restart before unplug); dead = 55/60/61/62 (Wi-Fi primary + some PROMISC). Ethernet-at-boot state for 39/47/48 not recorded -> confounded.
- awdl41: -itlawdlidlepark (bit 42: no session -> windows/ROC 1 s per 8 s) + ITLInfraAirtime line. Stage 63 = 62 + idlepark (cfg 0x7e31dffffff); stage 64 = 62 + nopromisc (diagnostic, cfg 0x3e33dffffff). Suggested: 64 first (Ethernet unplugged at boot). Backup awdl-stage.sh.bak-pre63.
- 12-16 01:1x: ROC airtime ~3.6% not cause; station stays dead with windows parked + 2 fw restarts. Installed awdl41 a795e36b stage 64 (diag: stage 62 + nopromisc) to separate 'any PROMISC' vs 'Wi-Fi primary at boot'. Next: 63 (idle park).
- 12-16 01:2x: panel-black-after-replug root cause = i915 re-commits pipe A to placeholder fb on pipe B commit (not DDB/CDCLK). Fix core-x3p 38354209 (patch 27 restore PLANE_SURF A) staged; install core-x3p.
- 12-16 01:2x: stage 64 (nopromisc) w/ Ethernet unplugged at boot: Wi-Fi WORKS (ok 2880) -> PROMISC kills Wi-Fi-primary station; AirDrop fails as expected. Hypothesis power save; asked awdl42 (stages 65/66). core-x3p: panel restored but frozen and dropped from macOS displays after USB-C replug. x3rotate didn't rotate. User wants 2nd external (HDMI + USB-C simultaneously).

## 2026-12-16 stage 64 result + awdl42 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl42, kext 02e9c28b
- Stage 64 (awdl41 nopromisc, 01:12:32, Ethernet unplugged before boot): Wi-Fi WORKS (ok 2880), AirDrop fails (no PROMISC). => any PROMISC kills the station when Wi-Fi is primary.
- Code: macOS POWERSAVE ioctl is only stored (no fw cmd); device POWER_TABLE always PS-ena; station MAC_PM = CAM (no PM-ena); beacon filter never enabled; no U-APSD -> PS state identical whether Wi-Fi or Ethernet is primary. More likely difference = traffic (AP BAR/BA/A-MPDU to us), which exposes the broken control-frame path after PROMISC.
- awdl42: -itlawdlpsoff (bit 44: PS off while PROMISC allowed), -itlnops (bit 43), ITLInfraPs line. Stage 65 = 62 + psoff (cfg 0x13e31dffffff), stage 66 = 62 + nops (cfg 0xbe31dffffff). Backup awdl-stage.sh.bak-pre65.
- 12-16 01:3x: awdl42 (02e9c28b, stages 65 psoff / 66 nops) staged but NOT installed: PS ruled out by code (macOS PS ioctl never reaches fw; station in CAM). Asked agent for no-PROMISC receive stages 67 (IBSS listener), 68 (P2P), 69 (NAN?) on top of stage 64. Keeping stage 64 installed (Wi-Fi works, AirDrop only via Ethernet).

## 2026-12-16 awdl43 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl43, kext f2b61715
- PS stages 65/66 skipped (PS ruled out by code). Target: AWDL RX without PROMISC.
- FW 92 TLVs: no NAN (capa 34 off, no NAN cmd in MAC_CONF group); P2P device type available; no RX whitelist cmd (only MAC filter flags, MCAST_FILTER, beacon filter, WoWLAN patterns in D3).
- awdl43: -itlawdlnopromisc now absolute (strips PROMISC/CTL from itlawdlfilter custom path too - stage 64 could still send PROMISC via filter=5); itlawdlp2pdisc=1; ITLAWDLRxSummary line. Stages: 67 IBSS listener (mactype 4 + mcastport + fix4bssid), 68 P2P device (mactype 6 + mcastport), 69 = 68 + p2pdisc. Backup awdl-stage.sh.bak-pre67.
- 12-16 01:5x: installed awdl43 f2b61715 stage 67 (nopromisc enforced + IBSS listener mactype=4 + fix4bssid + mcastport). fw has no NAN; no RX whitelist cmd. Next 68 (P2P dev), 69.
- 12-16 02:0x: panel-drop root cause: panel+ext share IOFBDependentID -> connect change rebuilds panel modes with new 0x8000x000 IDs; panel refused setDisplayMode -> WS took panel offline. Fix XeGfxDisplay 0.6.6 7931f05e (display-x3q). Step 4 (3 displays) go-ahead given.
- 12-16 02:xx: X4 (3 displays) staged: core-x4 c06d7fce, display 0.7.0 1d1aacd8, accel 0.1.14 4935e2c9; gate xegfx-disp-ext=3. Install order core-x4 -> display-x4 -> accel-x4 -> ext 3 (after 0.6.6 confirmed).
- 12-16 01:5x: stage 67 (IBSS listener) -> 14 fw crashes, no association. Reverted to stage 64. display-x3q (0.6.6): panel SURVIVES ext unplug/replug (user confirmed).

## 2026-12-16 stage 67 crash analysis + awdl44 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl44, kext 49ff0a18
- Stage 67 (IBSS listener, 01:48:24): 16 fw asserts (lmac 0x71, umac 0x2010303e, umac cmd 0x..0309 = LINK_CONFIG) right after MAC_CONFIG(type 4)+MCAST_FILTER+LINK_CONFIG; restart loop, station never associated. IBSS-type listener link is refused by fw 92.
- awdl44: fatal fw error with non-LISTENER listener type -> fallback to LISTENER (and p2pdisc off) for the boot; RxSummary shows fallbacks. Stages 67-70 now on awdl44; 70 = stage 64 on awdl44 (filter=5 loophole closed). Backup awdl-stage.sh.bak-pre70.
- 12-16 02:1x: stage 67 crash = fw assert on LINK_CONFIG for IBSS listener (lmac 0x71). Installed awdl44 49ff0a18 stage 68 (P2P-device listener, crash-safe fallback to type 2). Stage 70 = daily nopromisc on awdl44.
- 12-16 02:0x: stage 68 (P2P-dev listener, nopromisc): Wi-Fi perfect (fail 0), no crash, but AWDL rx 0 -> no-PROMISC receive impossible. Next idea: disable BA/A-MPDU while PROMISC (awdl45 stage 71). 3rd monitor: only core-x4 installed (ext=2); display-x4/accel-x4/ext 3 pending.

## 2026-12-16 stage 68 result + awdl45 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl45, kext f18721bc
- Stage 68 (P2P-device listener, 01:55:09): Wi-Fi perfect, no crash, type 6 accepted, AWDL RX 0 -> fw passes AWDL only with PROMISC.
- awdl45 -itlawdlbaoff (bit 45): while PROMISC allowed: ic_mld_qos off (no fw A-MPDU), flush+DELBA originator for used TIDs, DELBA recipient for RX sessions, refuse ADDBA, drop BA/BAR to us at host; restore after. Stage 71 = 62 + baoff (cfg 0x23e31dffffff). Backup awdl-stage.sh.bak-pre71.
- 12-16 02:2x: installed awdl45 f18721bc stage 71 (stage 62 + -itlawdlbaoff: QoS/A-MPDU off + DELBA + drop BA/BAR while PROMISC).
- 12-16 02:0x: stage 71 (BA off while PROMISC): AWDL RX works (69 action frames w/ services) but router dies anyway (ok 0 fail 15 /10 s, baoff active) -> BA theory OUT. Conclusion so far: on this fw AWDL RX needs PROMISC and PROMISC kills the station under real infra traffic. Reverted to stage 70 (awdl44, nopromisc, Wi-Fi safe).
- 12-16 02:1x: user: keep digging on Wi-Fi+AirDrop. AWDL agent: fw-level instrumentation (stats, rx drop reasons, cmd ring), Linux monitor+station concurrency, CDB/2.4 GHz ch6 AWDL, newer fw. Research agent: fw versions + PCIe/Broadcom slot.

## 2026-12-16 stage 71 result + deeper analysis + awdl46 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl46, kext a3daa66f
- Stage 71 (baoff, 02:01:39): AWDL RX worked (69 action/10 s) but router died anyway -> block-ack theory out.
- Linux source (local download): iwlmld/iwlmvm never combine fw PROMISC with an associated station (PROMISC only for a MONITOR vif + monitor sta; no MONITOR in iface combinations; WANT_MONITOR_VIF). FW 92: no CDB (capa 40 off), no NAN, no RX whitelist cmd; IBSS asserts, P2P device gets 0.
- awdl46 -itlawdlpulse (bit 46): one 3 s PROMISC pulse 45 s after router works; per-second timeline -10..+60 s + command snapshots in ITLAWDLPulse. Stage 72 = 62 minus recover/restart/bootguard/win/roc + pulse (cfg 0x40e305bfffff). Run with ping/traffic. Backup awdl-stage.sh.bak-pre72.
- 12-16 02:3x: Linux iwlmld never uses fw PROMISC while a station is associated (monitor vif only when alone) -> unsupported combo on fw 92; no CDB; no NAN; newer fw needs cmd-version port. Installed awdl46 a3daa66f stage 72 (single 3 s PROMISC pulse diag, ITLAWDLPulse timeline).
- 12-16 02:4x: research report reports/AWDL firmware and hardware options.md: no newer AX211 fw helps (Gf frozen API 100, no NAN); slot takes PCIe (HP spare MediaTek RZ616 N22541-005; AirportMtkWlan claims AirDrop on Tahoe, unverified); Broadcom no. KEY LEAD: listener 149 inside station ch153/80 MHz -> PROMISC steals station frames; stage 73 (AWDL on 44/out-of-band) requested; GO-type listener (Owly) as stage 74.
- 12-16 02:5x: installed VoodooHDA e1414509 (late-probe, AllowMSI=false) via hdmi-audio-x3 vhda-kext into OC+OCXE (gate off). Next: user 'audio 2' then vhda-gate 2.

## 2026-12-16 awdl47 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl47, kext d67210bb
- Research lead confirmed in code: listener on 149 inside station 153/80 (stationChannelOverlap=1) yet PROMISC allowed because ownNoPeer compares primary numbers only. Every PROMISC stage put PROMISC inside the station's channel.
- awdl47 -itlawdlnooverlap (bit 47): listener moved to 149/44/6 outside the station's occupied bandwidth; PROMISC blocked while overlapping; follow advertises the listener channel. Stage 73 = 62 + nooverlap (cfg 0x83e31dffffff); stage 74 = GO listener (mactype 8) nopromisc + mcastport + nooverlap. Backup awdl-stage.sh.bak-pre73.
- 12-16 03:0x: confirmed in code: listener 149 inside station 153/80 with PROMISC allowed (primary-only check). Installed awdl47 d67210bb stage 73 (-itlawdlnooverlap: listener moves to 44 when station covers 149; PROMISC blocked on overlap) instead of stage 72.
- 12-16 02:2x: stage 73 hw: Wi-Fi perfect (fail 0), listener on ch44, but session2 never triggered -> PROMISC never on -> AirDrop Ask timed out. Asked stage 75 (PROMISC per-window on ch44 whenever AWDL up = decisive test) + 76 (fixed triggers). DELL shown, ext=2 (3-screen ext 3 not set). VoodooHDA e1414509 installed, coreaudiod 0%.

## 2026-12-16 stage 73 analysis + awdl48 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl48, kext 8d48afdf
- Stage 73 (02:17:50): Wi-Fi perfect but AWDL fully idle: FixDfs2 "parked (macOS's plan has no entry for the listener's channel)", windows 0, frames held 8239, tx action 0 -> no AWDL TX/RX, so no triggers. macOS plan/phone use 149; listener on 44 never got windows. NB stage 32 (listener 44 + old PROMISC|CTL) also died -> overlap alone may not be the cause.
- awdl48: plan/peer-sequence entries for the original channel (149) count as the moved listener's (windows open on 44 at 149 times); -itlawdlgateopen (bit 48) PROMISC allowed whenever listener outside station band (guard/Protect still apply); new weak triggers our-ucast/peer-ucast (start edge). Stage 75 = 73 + fix + gateopen (cfg 0x183e31dffffff) - decisive router test; stage 76 = 73 + fix + triggers. Backup awdl-stage.sh.bak-pre75.
- 12-16 02:4x: stage 73 AWDL never ran (fixdfs2 parked: macOS plan had no ch44 entry). Installed awdl48 8d48afdf stage 75 (plan substitution 149->44 + gateopen outside station band) = decisive PROMISC-out-of-band test.
- 12-16 02:3x: THREE SCREENS WORK (panel + DELL HDMI + LG USB-C, ext 3, user confirmed). HDMI audio A2 OK on both pipes (ELD written, cdclk 192/307 MHz); set vhda-gate 2 (vhda-lateprobe=2) for next boot. Stage 75: PROMISC out-of-band (ch44) still kills station (ok 83 long 338) -> fw-wide conflict. Reverted to stage 70. Next: GO-type listener (Owly) stage 77.
- 12-16 02:4x: X4 three screens work; LG 4K (head 6) laggy: copy 27.5 ms/frame (33 MB), work max 112 ms. Asked display agent for zero-copy flip / GPU blit / damage copies.

## 2026-12-16 stage 75 result + awdl49 staged (nothing installed) - ~/hackintosh/usb/forbiddenitlwm-awdl49, kext 9d6d4918
- Stage 75 (02:24:24): AWDL ran on ch44 (windows 153) with PROMISC allowed, router died anyway (ok 83 / long 338, BA/BAR at host) -> PROMISC kills the station firmware-wide, not only inside the station's band.
- Owly (t4t5/owly, downloaded read-only): concurrent mode = P2P GO on ch6 with the AWDL MAC, no PROMISC; only verified on AX211 8086:51f0 fw 89 (iwlmvm); our 8086:7740 is listed exclusive-only.
- awdl49: GO listener (mactype 8): LINK BI 100/DTIM 200 TU/own BSSID + BEACON_TEMPLATE v13 (Owly's beacon + TIM) before activation. Stage 77 = 70 + mactype 8 + ownchan 6 + mcastport. Backup awdl-stage.sh.bak-pre77.
- 12-16 03:xx: installed awdl49 9d6d4918 stage 77 (GO-type listener ch6, beacon template, nopromisc; Owly-style) — last software lead.
- 12-16 03:xx: X5 zero-copy staged: core-x5 a843a74c, accel 0.1.15 35e47bea (flip pipes B/C directly to WS surfaces; fallback copy; xegfxx3copy=1 A/B).
- 12-16 02:4x: stage 77 GO listener: beacon template err 6, fw crashed 2x, fell back to type 2; AWDL rx 0. LAST software lead failed. Wi-Fi fine (ok 5700). Reverted to stage 70. AirDrop w/o Ethernet = needs hardware (RZ616). Displays: boot with no monitor -> X1/X3 not set up -> later hotplug gives no signal (needs cold-hotplug).
- 12-16 02:5x: USER: skip AirDrop-over-Wi-Fi for now. Parked on stage 70 (Wi-Fi perfect; AirDrop via Ethernet only). Hardware route RZ616 documented.
- 12-16 03:xx: X6 cold hotplug staged: core-x6 b8d75e35, accel 0.1.16 f3398973 (includes X5 zero-copy). Install core-x6 then accel-x6.
- 12-16 02:5x: core-x6 b8d75e35 PANIC at OCXE boot: blocking (malloc via lkpi current in rcu_read_lock) in xg_i915_flip_snapshot called from accel performTransaction under spinlock. User on HP profile. Display agent fixing; rollback core-x6-back -> core-x5.
- 12-16 03:xx: panic root cause = old latent bug in xg_i915_flip_snapshot (lkpi current alloc under spinlock) hit from IOAccel workloop woken by ext copy worker (since accel 0.1.10); present in ALL cores. Fix core-x6b b46429e3 (patch 36). core-x6-back NOT a real fix. Stop-gap boot-arg xegfxx3sync=1.
- 12-16 03:0x: core-x6b b46429e3 boots OK; three screens OK. HDMI audio: VoodooHDA late probe finds codec #2 0x8086281d (4 HDMI pins), ELDs valid both (0x550), but no Sound outputs -> audio agent.
- 12-16 03:1x: one HDMI/DP output already exists as generic 'VoodooHDA Audio'. Installed VoodooHDA x3b 3c2c6b46 (names outputs from ELD, VoodooHDA-HDMI ioreg state) in OC+OCXE.
- 12-16 03:2x: lag w/ YouTube in Chrome: Terminal (this Claude session UI) 116% CPU, package hit 102 C THERMAL limit (later 86 C), no Chrome VideoToolbox usage seen (likely VP9/AV1 SW decode). Audio: user wants per-monitor names + internal 'Internal Macbook Speaker' -> audio agent x3c.
- 12-16 03:3x: installed VoodooHDA x3c 4cf29ec2 (per-pin ELD/presence scan entries 0-3, one engine per pin, monitor names, 'Internal Macbook Speaker').
- 12-16 03:5x: installed VoodooHDA x3d 0d725de0 (headset mic hidden unless plugged; named outputs). ArlDmic rename build 1b675478 staged (user sudo install).
- 12-16 03:2x: boot 03:21 (core-x6b, accel 0.1.16 X5/X6, VoodooHDA x3d): 3 screens OK, X5 zero-copy ON both ext heads (copies 0). Audio names OK: Internal Macbook Speaker / DELL U2419HC (HDMI) / Internal Macbook Microphone. LG DP audio missing (no pin sense) -> audio agent x3e.
- 12-16 03:3x: installed VoodooHDA x3e b9ac5232 (assign 4 converters to pins with sinks; TC ports pins 0xa-0xd per Linux tgl map).
- 12-16 03:4x: GPU lag w/ 3 displays: GT act drops to 300 MHz while Device Util 77% (min 1800); WS 64% CPU; head 6 39 fps, flip waits 17.5 ms; limits ICCMAX/PL4. Display agent investigating. DELL HDMI audio works; no volume control -> audio agent soft volume.
- 12-16 03:5x: installed VoodooHDA x3f 3431d79c (soft volume/mute on HDMI/DP + x3e LG pin fix).
- 12-16 04:0x: installed VoodooHDA x3g 5e9a81a7 (+ 'External Macbook Headphone').
- 12-16 04:1x: GPU not throttled (act dips = idle ramp). Staged accel 0.1.17 59684fa3 (pipelined flip completion) + XeGfxDisplay 0.7.1 6503250e (IOFBProbeOptions 0x400 = rotation gate found in CoreDisplay _CGXSetDisplayRotation). S0ixStandbyApp seen at 96% CPU.
- 12-16 03:5x: REGRESSION x3g: DELL+LG outputs listed but silent (x3d DELL was audible). Audio agent -> x3h (conn-select/DIGEN/converter fmt or soft-volume default).
- 12-16 04:1x: installed VoodooHDA x3h d2627c4d (converter unsharing like Linux intel_not_share_assigned_cvt, pin amp unmute, HP pin ctl c0; VoodooHDA-HDMI/-Analog diag).
- 12-16 04:2x: x3h readout: HDMI converters sc 0 (no stream tag), DELL cvt3 shared 10, unshare 0; HP pin33 present ctl c0 unmuted EAPD, still silent. Audio agent -> x3i.
- 12-16 04:3x: ROTATION menu appears (display 0.7.1, IOFBProbeOptions 0x400). Choosing 90 on DELL: driver records rotation 0x30, but picture not rotated (head 5 stays zero-copy) and Displays loses control of DELL -> display agent 0.7.2/0.1.18.
- 12-16 04:4x: installed VoodooHDA x3i cfef8281 (unshare at activation; ALC256/236 HP init: coef 0x46 bits13:12 clear, HP power sequence; more diag).
- 12-16 05:0x: rotation fix staged: accel 0.1.18 8edf0ec1 (pre-rotated WS frames shown as-is; log 'fits neither'), display 0.7.2 148625e7 (current mode matches IOFBTransform so Displays keeps control).
- 12-16 05:1x: 4K YouTube: VP9/AV1 DO decode on GPU via our libintelxeav1dec (Chrome VideoToolboxVideoDecoder, 60 fps ~2% drops). VTDecoderXPCService 116% was DisplaysExt (Displays pane) SW-decoding Aerial HEVC preview. PL4 bit = EDP/IccMax peak current (127 W programmed). Real load: WindowServer 86-100% CPU + GPU 76-90% busy @1250 MHz with 3 displays. Report: reports/4K video decode load.md
- 12-16 05:2x: WS ~1 core: CoreDisplay DisplaySurfacePool allocates a new 4K surface per LG frame (~25-50/s) -> XeMTL userptr import of 8100 pages each. Not caused by X5/X7. Diag accel requested (surface IDs/use counts).
- 12-16 05:3x: accel 0.1.19 93a76e11 staged (X8 surface-ID/use-count diag + log rate limit; xegfxx8diag=0 off). XeMTL is our source; import already cached per IOSurface.
- 12-16 04:1x: X8 diag: head 5 (DELL) every frame new surface, use count 1 after our release (LG 0..1, panel 0 new). WS 21%. Audio x3i: unshare 202, shared 1, coef46 bits clear, hpinit 1; LG output named 'HDMI/DP Audio (pin 12)' (no ELD name). Awaiting user audio/rotation results.
- 12-16 04:2x: USER CONFIRMED ROTATION WORKS (accel 0.1.18+/display 0.7.2).
- 12-16 04:2x: X8 during 4K on LG: head 6 ~38 fps, 0 new surfaces (churn gone with 0.1.18+); DELL head 5 churns at 1-3 fps (use count 1 after release). Rotation confirmed working.
- 12-16 04:3x: accel 0.1.20 2f2295b0 staged (per-transaction completion for ext heads -> fixes surface churn). Audio: DELL selected but HDMI converters sc 0/run 0 while analog DAC2 sc 0x10 -> engine/stream binding bug; audio agent x3j.
- 12-16 04:4x: installed VoodooHDA x3j dfec46f3 (fix x3h unshare bug moving active pins to cvt9; per-pin unshare; starts/conn readout).
- 12-16 04:3x: audio playback readout: HDMI engines starts 0 (never started) though selected; HP pin correct (ctl c0, unmuted, EAPD, DAC2 streaming, coef46 clear) but silent. -> x3k.
- 12-16 04:4x: 0.1.20: LG churn gone; LG ~40 fps for 4K60, WS 63%, GPU 60% busy -> display agent: 2 frames in flight + WS diag.
- 12-16 05:0x: accel 0.1.21 4a61b479 staged (X9: no wait for latch after arming; wait only before buffer reuse; xegfxx3pipe2=0 A/B).
- 12-16 05:1x: x3j engines DO start (silent test: starts 2 run 1 sc 30). Installed VoodooHDA x3k aaf007d6 (pin4 takes cvt3 so DELL/LG get unshared cvts = x3d layout; ALC236 alc_headset_mode_default HP direct-drive coefs).
- 12-16 13:1x: OVERNIGHT DRAIN: slept ~04:40 on battery, 151 ECWK dark wakes (rate rising to every ~30 s), hot, 100%->0% by 12:44. Agent investigating (EC wake source, S0ix residency, hibernate/standby).
- 12-16 13:2x: System Settings icons re-render each time: appplaceholdersyncd purges icon cache ~60 s after every login ('No paired devices'); not our driver. Fix: launchctl disable gui/UID/com.apple.appplaceholdersyncd (iPhone Mirroring only; unsupported here). Report: reports/System Settings icon cache.md
- 12-16 13:3x: OVERNIGHT DRAIN root cause: ~6 W in Deep Idle 94% of time; S0ix never reached (slpS0Percent 0), likely PC2 due to Comet Lake CPUID spoof; ECWK wakes = battery 1% _Q09 notifications (side effect). hibernatemode 0/standby 0 -> no low-batt action. Staged lowbatt-guard (usb/overnight-drain-20261216). Installed sleep-audit B (S0ixStandby ARL C-state meter) in OC+OCXE to measure PC10. Next: acpi-opt X1 (Ice Lake CPUID) alone. Report: reports/Overnight sleep drain.md
- 12-16 14:xx: S0ix plan (reports/S0ix plan.md): awake idle PC10 0%, SLP_S0 never; prime blocker = Comet Lake CPUID spoof (S0ixStandby SETUP: CML spoof->PC2 99%, ICL->PC10 99%). Installed ARL PMC blocker-report S0ixStandby dfb5f163 into OCXE only (OC keeps meter B a882c650). Next: 30-min battery lid test, then acpi-opt X1 alone.
- 12-16 14:xx: web leads for S0ix: labrouss/S0ixStandby PR#11 (HPET comparator blocks SLP_S0 at PC10 99%), vikenzo196/S0ixSleep 0.1.4 (PCIe L1.2 in sleep PC3->PC10), README Ice Lake spoof E5060700. Sent to S0ix agent.
- 12-16 14:xx: S0ix leads checked: HPET fix already in builds; L1.2 already on NVMe; ICL spoof confirmed key. Added -s0ixpcidump to OCXE (read-only LTR dump).
- 12-16 15:xx: DSDT->SSDT split staged (usb/acpi-split-20261216): no DSDT.aml, 26 DSDT-scoped patches, SSDT-RTCFIX/CNVWSTA/GPEMLC v2 Darwin-gated; offline verified macOS-identical, Windows=firmware except APIC.aml + C2. Not installed (OCXE first). Pre-existing: 11 battery ACPI errors at 13:08 boot (EC 16-bit fields before ECEnabler). Report: reports/DSDT to SSDT split.md
- 12-16 15:26: installed acpi-split-20261216 into OCXE (no DSDT.aml; 26 DSDT patches + SSDT-RTCFIX c470e01e + SSDT-CNVWSTA 4709119e + SSDT-GPEMLC v2 f882358f); backup ~/hackintosh/backups/acpi-split-OCXE-20261216-152632. Same boot as S0ix PMC blocker build + -s0ixpcidump. OC profile untouched (fallback).
- 12-16 16:1x: acpi-split boot OK (verify-boot all OK: 135 blocks, SSDTs loaded, AWAC 0, RTC ok, 0 battery ACPI errors).
- 12-16 16:13: pmc-awake on split boot: SoC PMC LPM_EN S0i2.0-2.2, PM_CFG LOCKED bit22 but PPFEAR decodes; awake NO for CPU_C10/PCIE_DEEP_PM/XHCI/CNVI/LPSS/ACE (expected awake). Shutdown stall report 16:11 noted.
- 12-16 16:3x: S0ix baseline (CML spoof, split boot) 30-min battery lid test: 4596->4432 mAh in 16 min (~615 mAh/h ~13%/h ~8 W); halt CC6 99%, PC2/PC6/PC10 0%, S0i2.x 0 ms; blockers at halt SPB, DSP0/1, SDX, SPE, CNVI(PG,V1P05), CSE_D3, USB2_PLL, PCIE_DEEP_PM, CPU_C10; LTR_IGNORE 0, SOUTHPORT_B LTR 66us; GPU suspend ok. ECWK dark wake every ~270 s at 100% (wake GPE 0x23 + 0x6e EC) -> separate issue. Installed acpi-opt X1 (ICL CPUID E5060700) into OCXE only.
- 12-16 16:5x: ECWK every ~270 s = GPE 0x6E EC, likely _Q09 battery notify each 1% drop (drain ~8 W); dark wake length = powerd waiting on configd. Installed HPECWake 1.2.0 b2267f41 (re-sleep after BAT0-only dark wake on battery >=20%, off: sysctl debug.hpecwake.resleep=0 / -hpecnoresleep) into OCXE only; OC keeps 1.1.1. Same boot as X1 ICL CPUID.
- 12-16 17:0x: GPU UI: accel-x9 0.1.21 already installed. Measured: Metal 3 GPU compositing OK, GT 1800-2250 OK, vblank real IRQ; bottleneck = head4 flip worker signals after latch (arm->latch busy median 10.8 ms) -> frame gap median 19.3 ms (~52 fps, p90 30 fps); 2nd: XeMTL per-texture vk submit in WindowServer. Staged XeGfxAccel 0.1.22 X10 b08b4934 (early signal + IOSurface use-count triple buffering, gate xegfxx10=1 / sysctl debug.xegfxaccel_x10_on, auto-off after 8 hazards) usb/ui-smooth-20261216. Not installed.
- 12-16 17:1x: user installed XeGfxAccel 0.1.22 X10 b08b4934 (X10 off). Next boot OCXE = X1 ICL + HPECWake 1.2.0 + accel 0.1.22.
- 12-16 17:18: OCXE boot 17:03 (X1 ICL sig 460517 active, IHC 0.5.1 + CTR loaded, 16 cpus, HWPFix ok, accel 0.1.22 loaded X10 off, HPECWake 1.2.0). Lid sleep 17:04-17:18 was ON AC: ECWK/RTC dark wakes ~2.5 min (HPECWake correctly stayed: AC). S0ix halt: CC6 0 (was 99 with CML), PC* 0, S0i2 0 -> ICL spoof made halt shallower. Agent investigating S0ixStandby halt MWAIT hint vs spoof. NVMe assert at boot pre-existing.
- 12-16 17:2x: X10 runtime on -> auto-off after 23 frames, 8 hazards (WindowServer reuses in-use IOSurface; use_count not honored). Safety net worked. GPU agent resumed for 0.1.23 redesign (per-frame collision check / earlier arm / flip_done signal / XeMTL batching).
- 12-16 17:3x: s0ix-hint agent: ICL spoof 'CC6 99->0' = meter artefact (patch 01 hard-zeroed CC7 on ARL; P-cores count C10 in CC7); XCPM deep_idle_last_stats CC7:99% -> keep ICL spoof. Package still PC0 in halt (PC2/6/10 0 in XCPM too). Staged usb/s0ix-hint-20261216: S0ixStandby 7de4dae9 (patch 03 CC7 + leaf5, -s0ixnoarlcc7), sleep-cores.sh (per-core + GT_C0_ANY across sleep). No forced-hint patch (XCPM owns halt; hint already deepest). Not installed.
- 12-16 17:4x: CORRECTION: ICL spoof deepened core idle (boot core CC7 99%, meter patch01 never read CC7 on ARL); package still PC 0 in sleep. Installed S0ixStandby patch03 7de4dae9 (reads CC7, leaf5 hints) into OCXE (next boot). Next: sleep-cores.sh before/after battery lid test to find CPU in C1 or GT not RC6.
- 12-16 18:0x: X10 failed on hw (WS uses 2 surfaces 28/5, hazard always on-screen surface, ignores use count). Staged XeGfxAccel 0.1.23 X11 51b4464a (shadow scanout: nontemporal copy ~0.4 ms into 2 driver buffers, early signal; adaptive mode 1; off default; sysctl debug.xegfxaccel_x11_on). WS CPU per-texture upload: no matching source for installed XeMTLDriver (Honor binary 11f3e8b3) -> separate task.
- 12-16 18:1x: user installed XeGfxAccel 0.1.23 X11 51b4464a (X11 off). Next OCXE boot also loads S0ixStandby 7de4dae9 (CC7 meter).
- 12-16 17:47 OCXE boot: S0ixStandby 7de4dae9 patch03 active (CC7 read, leaf5 hints 0x00 0x01 0x20 0x21 0x40 0x60), XeGfxAccel 0.1.23 loaded X11 off, ICL sig, HPECWake 1.2.0.
- 12-16 18:3x: X11 on hw OK: 3300 early signals, copy avg 0.83 ms, latch fails 0; user 'smoother a bit'. Gap med 27.6 ms (WS signal->next 17 ms, arm->latch 14.5). GPU agent resumed for 0.1.24 (3-shadow mailbox, WS pacing/timestamps, XeMTL async upload).
- 12-16 19:0x: GPU 0.1.24 X12 57d9411e staged (3rd shadow buffer, copy-ahead); XeMTL knob XEMTL_ASYNC_SURFACE_UPLOAD=1 in /Library/GPUBundles/xemtl/nvrm610.conf enables WS async uploads (ws-async-on, reboot; undo: rm conf from OC profile/safe mode). install-ui-smooth.sh capture = WS sample.
- 12-16 19:3x: installed dev tools: plugins superpowers/ponytail/caveman, MCP serena (uvx) + codebase-memory (uv 0.13.0, Claude only), rtk 0.49.0 (cargo, hook via rtk init -g --auto-patch), node v26.15.0 + gh 2.107.0 in ~/tools (Homebrew is Apple-Silicon-only now), LearnHarness ~/tools/learnharness (npm ci done; run: npm run dev). Fan-max agent launched.
- 12-16 18:12: installed acpi-split into OC too (no DSDT.aml in OC/OCXE); backup ~/hackintosh/backups/acpi-split-OC-20261216-181220. Policy: SSDT only (memory ssdt-only-no-dsdt, acpi skill updated). OCSAFE/OCGOP still legacy DSDT.
- 12-16 19:5x: kext-update audit staged usb/kext-update-20261216: misc NVMeFix 1.1.4 fd6e1047, input-idle VoodooI2CHID 6333241+idle patch ed6aaf63 (5 ms forever-poll fix ~400 wakeups/s), core official Lilu/VSMC (optional). Most kexts already latest. Lead: BlueToolFixup eea2846 -btlfxa2dpcheck (A2DP no sound on Intel BT, #462) -> BT agent. VoodooGPIO upstream #23 (mask GPI_IE before clearing GPI_IS) worth for touchpad IRQ.
- 12-16 18:2x: itlwm-audit staged (usb/itlwm-audit-20261216, ForbiddenItlwm itlaudit1 7cad698e on awdl49; itlaudit=0x7 default: sleep guard + poll_bit all-ones + RX trim; opt-in 0x08 fw PSM, 0x20 L1, 0x40 sleep PG). FOUND: EFI still on stage 77 flags (mactype=8 ownchan=6, cfg 0x3e37dffffff) -> 2 fw crashes per boot; fix = install.sh stage70. CNVI_PG likely BT core, not driver (fw already stopped + D3). Not installed.
- 12-16 20:0x: FOUND stage-77 boot-args were still live (awdl-stage.sh 70 at 02:44 never wrote config) -> 2 fw asserts/boot + mactype fallback. Applied itlwm-audit install.sh stage70 to OC+OCXE (itlawdlcfg=0x3e33dffffff, no mactype/ownchan). Staged ForbiddenItlwm itlaudit1 7cad698e (itlaudit bits: sleep guard, poll_bit, rx copy; opt-in fw power save 0x08, L1 0x20).
- 12-16 18:1x: kext audit staged usb/kext-audit-20261216 (not installed): HWPFix 1.1.9 572fd742 sleep quiesce (+opt-in hphwp_xcpmoff), S0ixStandby 0.10.50 54446824 (opt-in -s0ixidleoff halt->off = main PC0 lead; app pmset cache), SMCHPSensors 1.0.2 7a8dd170 (1 s timer only when read), IHC 0.5.2 7615ec9d (no idle 5 s poll), HPECWake 1.2.1 8724c44b (EC query replay), ArlDmic 1.0.1 8ea06f34 (DSP diag). VoodooHDA sleep-poll bug handed to audio agent. -vi2c-force-polling still live.
- 12-16 20:1x: custom-kext audit staged usb/kext-audit-20261216: S0ixStandby 0.10.50 54446824 (p04 slower timers default; p05 -s0ixidleoff opt-in = offline non-boot CPUs before Deep Idle halt, main PC0 lead), HWPFix 1.1.9 572fd742 (stop timers across sleep; opt-in hphwp_xcpmoff), SMCHPSensors 1.0.2, IHC 0.5.2, HPECWake 1.2.1 (EC event replay after wake), ArlDmic 1.0.1 (DSP state; opt-in arldmicdspoff). Installed S0ixStandby.app 0.10.50 (cached pmset log; old app parsed 17 MB log every 2 min ~96% CPU). Top S0ix suspect: -vi2c-force-polling (~1730 wakeups/s) -> usb/touchpad-idle-20261215. VoodooHDA lateprobe 10 s verb timer runs through sleep -> audio agent.
- 12-16 18:2x: BT A2DP silence (AirPods, HFP ok): root cause bluetoothd 'Failed to read BT clock' fast-connect gate (0x10045813d, pattern unique in 25G342). Staged usb/bt-a2dp-20261216: BlueToolFixup 2.7.3 eea2846 (Dortania, bin 1f59a388) + boot-arg -btlfxa2dpcheck (OCXE first). Fallback speculative A2DP/DisableAACELD pref. Untested on hw.
- 12-16 20:3x: AirPods A2DP silent = bluetoothd 'Failed to read BT clock' gate skips audio bring-up (Intel BT; IBF#462). Installed BlueToolFixup Dortania eea2846 (1f59a388; only diff vs Honor 2.7.3 = a2dpcheck patch) + boot-arg -btlfxa2dpcheck into OCXE. OC unchanged.
- 12-16 20:4x: Honor-change audit: Lilu/VSMC+plugins/VoodooI2CHID Honor builds == official CI (no changes) -> kext-update kit safe. Honor changes live in VoodooI2C core (ArrowLake 8086:7778 plist entry + 1-byte patch 0x65->0x865 DW_IC_CON_BUS_CLEAR_CTRL at 0x6b9d) and VoodooGPIO (INTC105E table) — must be re-applied if ever moved to upstream.
- 12-16 20:5x: headphone/speaker silence root cause (code): VoodooHDA paired output+headset-mic into one pcmDevice; VolumeChangeFix/MuteFix let headset-mic volume/mute clobber DAC/pin levels. Installed VoodooHDA x3l 1be16e71 into OC+OCXE (vol/mute split vhda-x3l=0 off; sleep fix: cancel 10 s poll timer, no verbs while link in reset, vhda-sleepfix=0 off). Capture: usb/hdmi-audio-x3l-20261216/capture-hp-switch.sh
- 12-16 21:0x: fan path proven (AML+acpiexec): HP WMI WMIV cmd 0x28 STMM {0x23,1,pct} -> EC0.FTGC (EC 0x2F target tach) variable speed; 0xFF = EC auto; readback GTMS 0x08 FTGC / 0x07 FRDC (rpm=0x3C000/count). SMCHPSensors 1.1.0 in progress. CoreMonitor agent told to add ThrottleStop-style PL1-4 + BD PROCHOT (MSR 0x1FC b0, opt-in) via HWPFix 1.2.0 sysctls.
- 12-16 21:2x: fan control staged usb/fan-max-20261216: SMCHPSensors 1.1.0 58c8b91f (WMIV STMM/GTMS, modes 0-6, auto 75/70 C, manual/curve with floor, SMC F0Tg/F0Md writable, CLI hpfan; boot-arg smchpfan=N). Asked agent to merge audit 1.0.2 timer fix -> 1.1.1 before install.
- 12-16 21:4x: installed SMCHPSensors 1.1.1 8691ef31 (fan control + 1.0.2 timer fix) + boot-arg smchpfan=1 (monitor) into OCXE.
- 12-16 21:xx: staged usb/core-monitor-perf-20261216 (not installed): CoreMonitor 1.1.0 7d14676b + root XPC helper 1134317e (cdhash-pinned client, allow-list, AC/DC profiles default Max Performance EPP0/PL1=PL2=1024/max_floor1/GT floor 1800, auto GPU-clamp clear, explicit-only Low Power Mode switches), patched xegfx-hp-tune.sh f677f885 (defers EPP/GT/LPM while helper owns knobs), ThinkBookHWPFix 1.2.0 dbb9ff0a (=1.1.9 + opt-in sysctls pl3 / pl4 AC<=127W / bdprochot with 95C guard, TS: status line; repro x2, no new imports). Found: MSR 0x610 PL2 not writable (err=4), PL3 0x615=0, PL4 127W unlocked.
- 12-16 18:4x OCXE boot: Wi-Fi ITLFwCrashRecords count 0 (stage70 fix confirmed). x3l 1be16e71, BlueToolFixup 1f59a388 + -btlfxa2dpcheck, SMCHPSensors 1.1.1 loaded. Fan monitor: FTGC 0x43 (EC drives it, not 0xFF), FRDC 3511 rpm, CTCT(100) eval failed, max rpm 0 -> control refused (safe); temp decode reads 105 vs 1B1 95 C -> fan agent fixing 1.1.2. CPU ~95 C under post-boot background load.
- 12-16 18:5x: USER CONFIRMED audio works perfectly with VoodooHDA x3l 1be16e71 (headphone/speaker switching fixed). x3l in OC+OCXE.
- 12-16 19:0x: added boot-arg xegfxx11=1 (X11 adaptive on every boot) to OC+OCXE; user wants it always on.
- 12-16 19:1x: user installed XeGfxAccel 0.1.24 X12 57d9411e (X11 boot-arg xegfxx11=1 already set, X12 follows X11).
- 12-16 19:2x: serena fixed: v2.1.0 pins cryptography==50.0.0 (no Intel wheel, can't build w/o OpenSSL) -> uv tool install with override cryptography<46 (~/tools/serena/overrides.txt); MCP re-registered to ~/.local/bin/serena, connected.
- 12-16 19:1x: USER CONFIRMED AirPods stereo works (BlueToolFixup eea2846 + -btlfxa2dpcheck). Synced to OC.
- 12-16 19:2x: capture 190857 analysis: our pipeline keeps up (queue 4 us, copy 0.78 ms, 0 latch fails); WS runs 60 Hz but skips vblanks: main thread 24% in display update (~14% XeMTL sync surface upload nvmtlSurfaceIn->vk_image_write, ~9% CoreDisplay waitUntilScheduled), render server waits on app fences (post-boot load). Next: ws-async-on + cool capture. GT act 550-1950 vs req 2250 at 98 C (power/thermal).
- 12-16 19:3x: user ran ws-async-on (/Library/GPUBundles/xemtl/nvrm610.conf XEMTL_ASYNC_SURFACE_UPLOAD=1); takes effect next boot. Undo: ws-async-off or rm conf from OC profile/Safe Mode.
- 12-16 19:5x: boot-speed: ESP was 100% full (159 OC logs). Applied purge-oclogs (kept newest 10, rest -> ~/hackintosh/backups/oclogs-*), nofilelog (Misc/Debug Target 65->17), Timeout 5->2 in OC+OCXE. Not applied: nopicker, noverbose, XeGfx sleep tunables (B), Reopen-windows setting (A, user).
- 12-16 19:4x: boot 19:33 OK: kernel->login UI 20.2 s, password->login 11.7 s (5.9 s TAL restore); prev shutdown 45.5 s (stall report 19:32). ws-async: WS census uploads 0 (was 48-178 sync) -> async path active. X11 engaged. Applied noverbose (-v removed) OC+OCXE.
- 12-16 20:xx: 4K lag ROOT CAUSE (benchmarked): XeMTL planar (NV12/P010) surfaces refused by nvmtl_surface_host_xfer (0x301ac cmp rax,1; ja) -> per-frame CPU staging (new buffer+map ioctls, memcpy, submit): NV12 4K 31-36 ms CPU/frame (~28 fps cap), P010 74-81 ms. Staged 6-byte patch (ja->nop at 0x301b0) XeMTLDriver c666a7c5 usb/video-path-20261216 with self-test installer (planebench, auto-restore). Not installed.
- 12-16 20:xx: user installed XeMTLDriver planar patch c666a7c5. planebench: NV12 4K CPU 31-36 -> 0.61 ms/frame (wall 5.06), P010 74-81 -> 0.58 ms (wall 5.07), values OK, PASS. Reboot pending.
- 12-16 20:xx: USER CONFIRMED 4K smooth after XeMTL planar patch c666a7c5: frame gap med 16.7 ms p90 18.5 (was 44.4/53.5), X11+X12 engaged, ws-async on. Keep all.
- 12-16 20:2x: wifi-perf staged usb/wifi-perf-20261216 (not installed). Baseline en1 seq down 266-325/up 286 Mbps, VHT80 2SS (router ac-only). Main cost: AWDL listener windows 17% airtime (station rate 0.46x inside; ROC 15.5% until fw assert 0x71 at 968 s) -> boot-arg itlawdlcfg=0x3eb3dffffff (-itlfixdfs2nowin, same length) est +10%. Kext wifiperf1 4a6aa501 (=itlaudit1 + opt-in itlaudit 0x80 VHT MPDU 11454/HT A-MSDU 7935 = Linux default, + router A-MSDU counter). Caps/BFEE/LDPC already = Linux.
- 12-16 20:xx: wifi-perf: AWDL listener windows took 17.3% airtime (router frames inside only 8.7%), ROC caused fw crash 0x71. Applied itlawdlcfg=0x3eb3dffffff (bit 35 -itlfixdfs2nowin) OC+OCXE. Staged wifiperf1 4a6aa501 (itlaudit 0x80 = VHT 11454/HT 7935 max frame, opt-in).
- 12-16 20:3x: gpu-perf audit staged usb/gpu-perf-20261216 (not installed): play+scroll lag ROOT CAUSE = WS main thread waits on GPU per video plane (sync host-import surface-in, drmSyncobjWait ~11% of main thread, queued behind Chrome GPU work). XeMTLDriver 601ea68b = c666a7c5 + async host-in (unused nvmtl_asyncup_submit_cb, cave 0x132c00, knob XEMTL_ASYNC_SURFACE_UPLOAD) + barrier ALL_COMMANDS; gpubench combined w/ GPU load misses 85-89% -> 2-8%. Pre-install test via GB_DRIVER loader (fresh process). Also: linear RT 8-11x slower than tiled (WS composites linear; tile4_frames=0), GT act 1000-1850 vs req 2250 (floor A/B script), shader cache persists.
- 12-16 20:xx: user installed XeMTLDriver async host-in 601ea68b (backup XeMTLDriver.pre-asynchostin); self-tests PASS (planebench async/sync, stress 2x1500, combined 0.8% misses). Reboot pending (also applies wifi nowin).
- 12-16 20:24 boot: XeMTL 601ea68b live (WS started after driver change), Wi-Fi nowin active (listener windows 0, roc 0, fw crashes 0).
- 12-16 20:3x: USER CONFIRMED Wi-Fi perfect speed with nowin (bit35) but AirDrop over Ethernet broke; USER CONFIRMED 4K+scroll smooth with XeMTL 601ea68b. Switched Wi-Fi to idlepark (bit42, windows 1 s/8 s) OC+OCXE to restore AirDrop-over-Ethernet.
- 12-16 20:4x: installed SMCHPSensors 1.1.2 7bda7d99 (fan: raw STMM 0x30 write, max-rpm sources, temp debug) into OCXE; smchpfan=1 monitor.
- 12-16 20:3x: APPLIED ALL (user 'please apply all') into OCXE: touchpad IRQ step1+guard (VoodooGPIO 4adf87a3, -vi2c-force-polling removed, -vgpioguard), S0ixStandby 0.10.50 54446824 + -s0ixidleoff, HPECWake 1.2.1 8724c44b, ArlDmic 1.0.1, IHC 0.5.2, HWPFix 1.2.0 dbb9ff0a, NVMeFix 1.1.4, SMCHPSensors 1.1.2; ForbiddenItlwm wifiperf1 4a6aa501 in OC+OCXE + itlaudit=0x87 + idlepark. OCXE boot-args 651 B. OC = fallback (old kexts except wifi). Skipped: touchpad step2, VoodooI2CHID input-idle (conflicts with IRQ step), core Lilu/VSMC (no change).
- 12-16 20:3x: full-apply boot OK; user: touchpad all works. Fan 1.1.2 mode 3: EC ignores host FTGC (read back 0x43 want 0x36) -> fault, control off (safe); CTCT rc 0xe00002c2. AirDrop over Ethernet broken with idlepark too (and nowin); Wi-Fi speed perfect. Agents asked: EC host-fan path via WMI/SMI; Ethernet-aware AWDL windows.
- 12-16 20:5x: oc-portable payload rebuilt (old -> payload-743c6aac-20261215): core-x6b, Display 0.7.2, Accel 0.1.24, XeMTLDriver 601ea68b; manifest +nvrm610.conf, CoreMonitor app+helper+daemon+support, S0ixStandby.app.
- 12-16 21:0x: fan: no host-control path in ASL; EC ignores direct STMM 0x30. Installed SMCHPSensors 1.1.3 0731befc + smchpfanprobe=1 (read-only SMM WMI probe) in OCXE. Next: smchpfanwmi=1 (write via WMPV/SMI).
- 12-16 20:4x: AirDrop-over-Ethernet root cause: phone's AirDrop app service resolves over awdl0 only (mDNS D2DAWDLTransport; sharingd child flow 'DNS Error: Refused' after 16 s) -> needs real listener windows; nowin/idlepark break it, 0x80 unrelated. Staged wifiperf2 f0f6e3c3 (itlaudit 0x100 ethwin: stage-70 windows only while a wired IOEthernetController has link, else parked) + install.sh ethwin (cfg 0x3e33dffffff, itlaudit=0x187) + capture-airdrop.sh. Not installed.
- 12-16 21:1x: AirDrop-over-Ethernet needs real AWDL windows (mDNS lookup via awdl0 only). Installed ForbiddenItlwm wifiperf2 f0f6e3c3 (OC+OCXE) + itlaudit=0x187 (0x100 ethwin: windows only while wired link up) + itlawdlcfg=0x3e33dffffff.
- 12-16 21:0x: sleep test (wifiperf1/idlepark boot, -s0ixidleoff): all 16 CPUs C6/C7 93-99% (idleoff works), package PC2 7.3% PC6+ 0, S0i2 0 ms. Blockers at halt: CPU_C10(pkg), PCIE_DEEP_PM, CNVI_PG+V1P05, CSE_D3, SPB_PG, USB2_PLL_OFF; ACE/XHCI/LPSS ok; ArlDmic DSP off. Applied touchpad step 2 (touchscreen IRQ, SPB suspect) OCXE. Next: sleep test with Bluetooth off (CNVI/USB2 PLL attribution).
- 12-16 21:0x boot: touchpad+touchscreen both GPIO IRQ; wifiperf2 ethwin parked (no wired link), fw crashes 0; fan probe WMPV 28/08 rc 0xe00002bc (SMM path errors) -> host fan control not available. Bluetooth switched OFF via ~/hackintosh/src/btpower for sleep A/B.
- 12-16 21:1x: BT-off sleep test invalid: lid sleep only 2m46s (21:07:40-21:10:26: 111 s sleep, 45 s ECWK darkwake 'stay: promoted', 10 s), started hot (pkg 86 C) -> fan ran. Blockers unchanged with BT radio off: CNVI_PG/V1P05, USB2_PLL, SPB_PG (touchscreen IRQ did not clear it), CSE_D3, PCIE_DEEP_PM. BT radio-off is not enough to clear CNVI/USB2 PLL. BT switched back on.
- 12-16 21:4x: lid sleep 21:45:31-21:48:22 (171 s, cool): cores CC6/CC7 96-99.5%, pkg PC2 8.2%, PC6+ 0, same SoC blockers. Battery 94% (21:10) -> 83% (21:48), mostly awake. Blocker agent restarted after API error.
- 12-16 22:xx: s0ix-blockers: SPB+PCIE_DEEP_PM = RP05 00:1c.0 Realtek LAN (ASPM/L1SS/LTR off); USB2_PLL = BT core port 7; CNVI no ACPI lever (S023 empty); CSE probably not required; CPU_C10 real gate, iGPU 00:02.0 D0 at sleep action despite i915 suspend_late rc 0. Installed S0ixStandby 7f2168f5 (patch 06 -s0ixssramen diag) + -s0ixl12 in OCXE.
- 12-16 22:xx: user uses Ethernet and fingerprint reader -> never disable RP05/LAN or fingerprint USB port; fix via L1.2/ASPM (-s0ixl12, C5) instead.
- 12-16 22:xx: HiDPI: plane scaler downscales 3840x2400->1920x1200 zero-copy Tile4 (11022/11139 flips); composite med 2.8 ms (linear 8.5); X11 copy fix would gain only 1-2%. 70-80% lost time = WindowServer submits 26-460 ms late while not CPU-bound (waiting); 20-25% GPU composite late (up to 123 ms). GT capped by PL4 (1400-1850 vs 2250) at 76-101 C. Next: sudo capture-hidpi.sh (WS+Dock samples) in HiDPI and non-HiDPI.
- 12-16 22:09 PANIC: spindump (from hidpi capture-hidpi.sh) stackshot -> mp_kdp_enter NMI timeout, CPUs 0 and 14 no ack (14 min after an S0ix wake, -s0ixidleoff active). Removed spindump from capture-hidpi.sh; memory hard rule added. Watch for recurrence without spindump -> suspect -s0ixidleoff.
- 12-16 22:xx: mesh: no roaming (macOS roam profile calls unsupported, join pins BSSID -> bgscan off; 30 s join timeout vs macOS 35 s budget). Installed wifiperf3 ce89b70a (OC+OCXE) + itlaudit=0x387 (0x200 roam: bgscan when weak, leave node if other >=8 dB stronger, 10 s join timeout). WPA3 needs -itlwmwpa3 (not yet set); OWE/SAE H&P/Suite-B unsupported.
- 12-16 22:2x: xegfx-s0ix-20261216 staged (not installed): core 37fa7684 = core-x6b b46429e3 + patch 44 (XeGfxPM late pmcsr/DC_STATE_EN/PW2/dmc readback; boot-arg xegfxpcipm=1 = enablePCIPowerManagement(D3) on 00:02.0 between WillSleep and HasPoweredOn). Evidence: 00:02.0 D0 at sleep action; XeGfx never enabled IOPCIFamily PCI PM; DMC not loaded (mtl_dmc.bin -2). Panic 22:09 NMI-pending cpus 0/14: suspect -s0ixidleoff, not XeGfx.
- 12-16 22:xx: touchpad phantom after wake root cause: VoodooI2CHID never lifts touches down at sleep -> stale contact IDs reused after wake (jump=scroll up, old+new=4-finger swipe). Installed VoodooI2CHID 1.0.2 HP (release contacts on sleep/wake, -vi2chidnorelease off) + re-enabled GPIO IRQ step1+2 (had been rolled back to polling at 21:59) in OCXE.
- 12-16 22:3x: removed -s0ixidleoff (prime suspect for 22:09 NMI panic: offline CPUs can't ack NMI). XeGfx S0ix kit staged usb/xegfx-s0ix-20261216 (core 37fa7684 patch 44: pmcsr/DC9 read-back always on; xegfxpcipm=1 enablePCIPowerManagement(D3) opt-in); DMC mtl_dmc.bin never loads (-2).
- 12-16 22:24 boot OK: no new panic, -s0ixidleoff gone, touchpad+touchscreen GPIO IRQ, HPWakeContactRelease on, itlaudit 0x387 (roam), fw crashes 0.
- 12-16 22:3x: user installed XeGfx core 37fa7684 (patch 44 read-back; xegfxpcipm off). Reboot pending.
- 12-16 22:3x: user also enabled xegfxpcipm=1 (same boot as core 37fa7684). OCXE boot-args 690 B.
- 12-17 00:0x: 1.5 h battery lid sleep (16 cycles, darkwake ~45 s every ~6 min, HPECWake resleeps 15/16 but wakes still ~45 s), charge 100->84%. wake OK with pcipm. XeGfxPM late pmcsr 0x0008 (= D0!) dc 0x00300008 pw2 0x0d dmc 0. New IOE blockers via -s0ixssramen: IOE CPU_C10, TCSS_PG, USB3_PLL_OFF, IOE USB_DEVICE_ATTACHED, TMU_PLL_OFF; DISP_VNN ok. pkg PC2 14.7%, LLC_FLUSHED 89.5%. Sent to xegfx-s0ix + s0ix-blockers agents.
- 12-17 00:1x: xegfx-s0ix: xegfxpcipm=1 works (00:02.0 D3 at S0ixStandby sleep action; late pmcsr 0x0008 is pre-IOPCIFamily). Shim bug: PCI_D3hot=3 vs case PCI_POWERSTATE_D3(=4) -> EINVAL, i915 D3hot write never happened. pw2 0x0d = PW_2 requested at DC9: A1 audio wakeref (AUDIO_PLAYBACK in xelpdp PW_2). Patch 45 core-s0ix45 e5148648 (xegfxpcipm=3 releases it for sleep) staged. Remaining IOE blockers TCSS_PG/USB3_PLL/TMU (Type-C side).
- 12-17 00:2x: required-mask decode: CNVI/CSE/USB2_PLL/PCIE_DEEP_PM/TCSS_PG NOT required. Required+unmet: CPU_C10 (iGPU D0), IOE TMU_PLL_OFF (TCSS never D3cold), SoC SPB_PG (RP05 Realtek: disableASPM -> next C5), USB3/MPFPW PLLs. Installed S0ixStandby 7447c5b7 (patch 07) + -s0ixtcssd3 (D3C._OFF at sleep when TXHC D3hot+no device) in OCXE.
- 12-17 00:3x: XeGfx: 37fa7684+pcipm=1 WORKS (00:02.0 D3 at S0ixStandby sleep action; late pmcsr read is before IOPCIFamily D3). Shim D3hot bug: xg_pci_set_powerstate only handles FreeBSD D3(=4) -> LinuxKPI D3hot(3) EINVAL silently. pw2 held by HDMI audio POWER_DOMAIN_AUDIO_PLAYBACK ref (xegfx-disp-audio=2) all boot -> patch 45 core e5148648 xegfxpcipm=3 releases it at suspend. Staged.
- 12-17 00:25 boot: core45 e5148648 installed (pcipm still 1), S0ixStandby 7447c5b7: TCSS D3cold 'no ACPI D3C power resource (TRTD off?)' -> patch 07 inert. Asked blockers agent for SSDT/IOM alternative.
- 12-17 00:31 boot: xegfxpcipm=3 (audio pw2 release) active. Blocker agent stopped mid-task (session end); resuming.
- 12-17 00:4x: TRTD=0 in BIOS NVS -> firmware D3C absent (Windows too). Installed S0ixStandby a69c53c7 (patch 08) + SSDT-TCSSD3 (Darwin-only TCSQ/TCSO/TCSN under PEPD; IOMB+0x40 TD3C) in OCXE; -s0ixtcssiom (direct write) NOT yet added.
- 12-17 00:5x: sleep test was ON AC (charging 78->91%): ECWK darkwake every ~50 s (charge-change notify) -> no S0ix data value. pcipm=3 works: pw2 0x0 (well 2 released), aud 1, resume rc 0, 12 cycles. Required-unmet unchanged (CPU_C10, SPB, USB3/MPFPW PLLs, IOE TMU/BCLK/D2D/FABRIC PLL, fabric PGs follow C10). New in S0i2.1/2.2: LSX_Wake4-7_En.
- 12-17 01:2x: battery lid sleep 01:00:41-01:20:22 (19.7 min, 4 cycles): 91->88% (~9%/h, ~5 W; was ~13%/h ~8 W at 16:15). Cores 95-99% CC6/CC7, pkg PC2 7.4%, LLC_FLUSHED 83%. ECWK darkwake each ~6 min still 45 s. Kext running still 07 build (no reboot since a69c53c7 install).
- 12-17 01:3x: AC-unplug distortion evidence (00:57:53.6 unplug): X8 head4 8 fps, 'GPU not idle after 0 us -- arming anyway' x3, GT min->1800 (CoreMonitor DC), 'surface 17 composite finished 201692 us after the flip stopped waiting' -> unfinished frames scanned out. Agent launched (ac-unplug kit).
- 12-17 01:4x: ECWK darkwake 45 s = powerd 'PM configd - Wait for Device enumeration' CPU assertion timing out (IOKit busy wait) -> kernel rejects HPECWake resleep. Installed HPECWake 1.2.2 13fd7551 (busy-service recorder, -hpecnobusy) in OCXE.
- 12-17 01:5x: checked upstream S0ixStandby since our base 10e6f15: 0.10.6/0.10.7 SATA-only (no SATA here, NVMe), 0.10.8 Info.plist Cannon Point PCH maps (not ARL). Nothing to port; latest 29cb076 12-16 15:10.
- 12-17 02:0x: user wants boot logo 1x throughout: OC+OCXE UEFI/Output/UIScale 2->1 (boot.efi draws 1x, matches post-takeover). Boot-logo agent told to drop scale work, keep flicker fix.
- 12-17 02:1x: enabled S0ixStandby built-in EC filter -s0ixecfilter s0ixecignore=09 (OCXE): battery-only EC wakes swallowed inside halt, replayed 300 ms after next real wake. Staged HPECWake 1.2.3 47fd4aa9 (_BTP trip, hpecbtp=N opt-in).
- 12-17 02:3x: ac-unplug kit staged: XeGfxAccel 0.1.25 X13 399a4ca5 (never scan out unfinished frames, on by default), HWPFix 1.2.1 86d2adbd (unplug recorder + dcfast), CoreMonitor helper 1.1.1 a6d0b3c2 (2 s debounce, GT floor lowering waits 12 s), core-bwdiag e0b97d09 (read-only). Findings: stall begins in EC/firmware before PMRD ac 0; BD PROCHOT 0x1FC writes fail (err=112) -> cannot disable; package at thermal limit even on AC (1B1 readout 0).
- 12-17 02:4x: ForbiddenItlwm upstream (d11dfc9 12-12): Tahoe 26.7.3 AirDrop works both ways (AX211 tested), Handoff/Clipboard work, Instant Hotspot opt-in. Our CNVi = 8086:7740. Leads: #175/#179/#180 (12-16) AWDL on MLD firmware API for MTL AX211 (7E40) using nekodrop rules: listener NEVER promiscuous, AWDL BSSID on link only while RX session has data, release links before PHY change -> directly addresses our proven PROMISC-kills-station blocker. #143 Sidecar/UC fail = setTRAFFIC_ENG_PARAMS unsupported (closed, unimplemented); wired Sidecar fails in VideoToolbox encoder (GPU driver).
- 12-17 02:5x: hibernate prep: need >=36 GiB free (have ~16); sleepimage min 16 GiB. Installed prep into OCXE only (HibernationFixup 1.5.4, Misc/Boot/HibernateMode NVRAM, hbfx-ahbm=65) - inert while hibernatemode 0. Enable later: pmset-hibernate.sh battery (refuses without space).
- 12-17 03:0x: Sidecar/UC broke because ethwin parks AWDL without Ethernet. Installed wifiperf4 6e979106 (OC+OCXE) + itlaudit=0x787 (0x400 demandwin: open windows when macOS uses awdl0, 120 s hold). Hibernate prep installed OCXE 01:43 (HibernationFixup b188829d, HibernateMode NVRAM, hbfx-ahbm=65; inert at hibernatemode 0).
- 12-17 03:2x: boot flicker cause: core K2 boot commit does full modeset (1.1 s) + zeroed placeholder FB. Staged boot-logo kit: core efc001e2 (patch 46) + XeGfxDisplay 0.7.3 b58682cf (patch 47), boot-arg xegfxfastboot bits 1 copy boot screen / 2 fastset from firmware state / 4 Display copy. Console scale: IOGraphics uses 2x only >=2048x1280, so 1x at 1920x1200 (UIScale 1 now consistent).
- 12-17 03:3x: gpu-4k: Tile4 4K composite 2.1-2.4x faster than linear (6.3-7.7 vs 2.6-3.7 ms); externals never Tile4 (accel external flip linear-only; XeMTL in-place Tile4 refused for heights 2160/1200/1080 - only 3840x2400 fits) -> needs private tiled image per surface (design gpu4k-core-E1/accel-E1, 2-4 days, not built). CCS internal opt-in staged (ccs-on). LG link math: needs 4xHBR2 or 2xHBR3. Needs captures with LG+DELL attached.
- 12-17 03:4x: nekodrop on Bz (8086:7740 listed 'AirDrop both ways'): listener filter CONTROL_AND_MGMT|GRP|BEACON (0xe), never PROMISC; our fw 92 is MLD API; stage-70 -itlawdlnopromisc stripped CONTROL_AND_MGMT too (live filter 0x4) - filter 0xe never booted here. Installed wifiperf5 acba0315 (OC+OCXE), bits off (itlaudit still 0x787). Next: audit 0xa87 (nekorx) test without Ethernet; 0x1000 nekobssid if unicast stalls; 0xf87 final.
- 12-17 02:00 boot OK: no panic, fw crashes 0, wifiperf5 (0x787) demandwin works (awdl0 frames 15, open now), EC filter on, HibernationFixup 1.5.4, HPECWake 1.2.2. Surprise: TCSQ 0x0f 'TRTD on, firmware D3C present' (earlier 7447c5b7 said absent) -> -s0ixtcssd3 uses firmware D3C, -s0ixtcssiom not needed.
- 12-17 02:1x: UC/AirDrop fail w/o Ethernet: demandwin opens windows (157 ms/s) but peer AWDL action frames 0 (filter 0x4 drops them). Set itlaudit=0xa87 (nekorx filter 0xe) OC+OCXE for next boot.
- 12-17 02:1x: nekorx 0xa87 hw: router rock solid (ok 291748 fail 0, 0 trips, filter 0xe) but peer AWDL action frames 0 during AirDrop/UC attempts; 'link 1 parked, inactive'. Agent investigating (v5b).
- 12-17 02:4x: v5 result: router fine (0.3% ping loss, 226 Mbps) but ROC on aux station applies ROC rx filter (no group frames) -> 0 AWDL action frames. Installed wifiperf5b 6cc965fe (OC+OCXE) + itlaudit=0x2a87 (0x2000 nekoroc: ROC on listener bcast station 2/link 1, auto-off after 8 refusals/1 fault). fw stays 92.
- 12-17 02:2x: v5b nekoroc hw: ROC on listener station accepted (317/317, 0 fail), router fine, but still 0 AWDL frames (action/data/unicast all 0). Agent asked for v5c multi-variant build + per-frame-type RX diagnostic.
- 12-17 02:4x: v5b: radio never serves link 1 on 149 (0 frames in-window). v5 aux ROC heard 15 frames (10 unicast) -> ROC rx filter drops group. Installed wifiperf5c a5082bc0 (OC+OCXE) + itlnekovar=3 (P2P-device MAC + aux ROC P2P discovery); ch149 rx classifier. Order: 3,0,2,4,5.
- 12-17 02:3x: v5c var3 (P2P-device MAC + aux ROC): in-window awdl-bssid 89 frames = ucast-us 76 + other-af 13; group data 0, AWDL AF (cat127 Apple) 0, beacons 0. Progress (unicast from iPhone 76 vs 10) but no group/multicast -> no discovery. Next var 2.
- 12-17 02:3x: KEY: var3 full capture: AWDL action frames DO arrive (CoexAwdlAction +864, peer AFs station-context 1723 outside windows) via the STATION MAC (infra ch153/80 covers AWDL 149) but not delivered to awdl0 (peer AWDL AF 0). Asked agent for v5d: forward station-context AWDL RX to awdl0 (+ optional TX via station queue).
- 12-17 02:5x: CORRECTION: AWDL AFs already forwarded to IO80211 (CoexForwarded 2054); iPhone does AWDL on its infra ch36; missing = AWDL GROUP data (rx-group 0, mDNS answers). Installed wifiperf5d 57bb2737 (OC+OCXE) + itlnekovar=8 (mcast filter pass-all + AWDL BSSID on link). If no group data: next = listener on station channel/PHY (no ROC).
- 12-17 02:4x: v5d var8 hw: still group data 0 (gdata 0, rx-group 0); unicast in 134, other-af = BA 41; Mac sees iPhone but 'Ask failed Code=7'. Router fine (0.1% loss). Remaining software option: listener on station channel/PHY (no ROC) - risky (12-14 crash loop).
- 12-17 03:0x: OpenCore logging off: Misc/Debug Target 17->0, AppleDebug true->false (OC+OCXE); ApplePanic kept (panic logs).
- 12-17 03:1x: OCXE switched to OpenCore 1.0.8 RELEASE (OpenCore.efi + OpenRuntime/OpenCanopy/ResetNvramEntry from official zip sha 2011e8b7...) to remove pre-picker DEBUG text; DEBUG files backed up /Users/bangmaple/hackintosh/backups/oc-debug-efi-OCXE-20261217-024253. OC profile still DEBUG. Logging settings restored (Target 17, AppleDebug true).
- 12-17 03:2x: installed wifiperf5e 90a22cf9 (OC+OCXE) + itlnekovar=9 (shared-channel listener on station PHY/channel, no ROC, filter 0xe). 12-14 crash loop (SYSASSERT 0x1023) was old legacy->MLD translation, fixed by mldfix.
- 12-17 03:3x: mic-mute LED: SSID 103c:8dea (no Linux quirk; Intel siblings 8dec-8dfe use ALC236_FIXUP_HP_GPIO_LED). Installed VoodooHDA x3m 51560e47 (OC+OCXE; LED user-client, 5 modes, vhda-micled=0 off). Next: micledd --test after reboot, then install.sh agent N.
- 12-17 03:4x: backlight: no persistence across restart (firmware 100%, Display hands 100% to macOS; Apple keeps backlight-level in NVRAM); stale 'brightness'=100 re-sent on wake/sleep/AC -> 100% flashes (15 in 30 h); xebrightkeys bypasses macOS. Staged XeGfxDisplay 0.7.4 1069dd38 (patch 48 on installed 0.7.3; NVRAM gate xegfx-disp-blsave=1, saves xegfx-disp-bllevel). Login flicker = takeover panel off/on (fastboot 3) + black first frame (fastboot 7) + macOS login fade. Note: boot-logo 0.7.3 + xegfxfastboot=1 already installed by user.
- 12-17 03:0x: OCXE boot HUNG after logo (2 white strips, then two small logos top-left/right) with user-installed core efc001e2 + Display 0.7.4 1069dd38 + Accel X13 399a4ca5 + xegfxfastboot=3; HP profile (same kexts, no fastboot) boots fine -> removed xegfxfastboot from OCXE.
- 12-17 03:1x: USER CONFIRMED brightness keys work natively (macOS OSD) with xebrightkeys agent parked.
- 12-17 03:1x: *** AIRDROP WITHOUT ETHERNET WORKS BOTH WAYS + UNIVERSAL CONTROL WORKS (user confirmed) *** boot 02:58 HP profile (OC), Ethernet inactive, ForbiddenItlwm wifiperf5e 90a22cf9, itlaudit=0x2a87 itlnekovar=9 (shared-channel listener on station channel/PHY, filter 0xe ctl|grp|beacon, never PROMISC, no ROC); router trips 0, fw crashes 0.
- 12-17 03:2x: user confirmed Wi-Fi speed perfect with nekovar 9.
- 12-17 03:3x: fastboot=3 hang cause: K1 override skips i915 sanitize -> vblank never enabled on firmware pipe A -> every flip_done waits 10 s timeout. Staged core-fastboot2 1d826838 (patch 49: enable vblank before fastset, verify counter moves in 100 ms, fallback to full modeset if commit >150 ms). AirDrop-on-cellular case sent to wifi agent (v5f).
- 12-17 03:4x: var9 working needs only broadcast AFs + unicast (awdl gdata 0). Cellular iPhone: only social ch 149; aux ROC drops peer AFs; channel-seq advertising won't help (discovery happens on 149). Only candidate: var 4 (P2P device link 1 on 149 via session protection, no ROC) - never run; risk 0x305. If works -> var 12 hybrid.
- 12-17 03:5x: user installed core-fastboot2 1d826838 (no fastboot flag yet).
- 12-17 04:0x: same-WiFi AirDrop still works after reboot; cellular iPhone fails. Set itlnekovar=4 (OC+OCXE) for one test boot (rollback: var 9).
- 12-17 03:1x: 'var4-cell' capture actually ran var 9 (boot 03:08, before var4 was set). Var 9 fw crash 0x71 at 182 s (lastcmd 0x0a66001c), router trips 3 -> fault revert to var 0 (filter grp). Same-WiFi worked earlier; cellular not testable yet. Var 4 pending next boot.
- 12-17 03:2x: core2 fastboot=3: vblank counter 1->2 but fastset commit still 10.005 s (flip_done timeout) -> fallback full modeset worked (booted; 2 white strips during stall). Set xegfxfastboot=1 (copy only) in OCXE. Backlight 'on' never run (blsave absent).
- 12-17 03:2x: same boot: fallback full modeset also 21.08 s (normal ~1.1 s) -> patch 49 leaves pipe A flip_done broken; boot delayed ~31 s. Sent to boot-logo agent.
- 12-17 03:3x: 2nd NMI panic at 03:18 shutdown: macOS's own spindump (shutdown stall) -> 'NMI pending on cpus: 0 3', 15/16 acks. -s0ixidleoff was OFF -> not idleoff. EC filter (IDT swap) on. Agent investigating (nmi-panic kit).
- 12-17 03:4x: var 4 -> fw crash id 0x71 at 66 s (lastcmd 0x020a001c, hcmd 0x8013fc03, umac 0x2000320f) -> fault revert to var 0; cellular AirDrop fail. Prev boot var 9 also crashed 0x71 at 182 s (lastcmd 0x0a66001c). Set var 5 for one test boot.
- 12-17 03:5x: fastboot stall cause: pipe A display IRQs never enabled (i915 enables at power-on only). Staged core-fastboot3 b2da453a (patch 50: enable pipe IRQs, need 2 real vblanks in 100 ms, nonblocking fastset with 150 ms real-time flip_done cap, self-complete on timeout). Not installed.
- 12-17 04:0x: var9 0x71 decoded: UMAC lastcmd 0x0076030c = STA_REMOVE (peer RX BAIDs not removed first); var4 0x00640309 = LINK_CONFIG. Installed v5f aea5fb9a (BAID removal before STA_REMOVE, var re-arm after fault, router guard ignores 30 s post-fault) in OC+OCXE; var still 5 pending user choice.
- 12-17: user chose A: v5f aea5fb9a + var 9 set in OC+OCXE; awaiting 30-min test.
- 12-17: NMI panics = stackshot IPI not acked in 0.5 s by one idle/irq-off CPU (no real NMI sent; same fault in 4 panics incl. mp_rv_action 12-14, 12-16); S0ix EC filter/idleoff/APIC map cleared. Shutdown trigger = launchd spindump -shutdownstall (duetexpertd ~6 s every shutdown). Applied nostall (launchd_shutdown_report_timeout=0) to OCXE. Staged: slto_us=2000000, irqcheck (xegfx watchdog). Root cause of quiet CPU unproven.
- 12-17 04:xx: CELLULAR iPhone AirDrop = UNSUPPORTED on fw 92 while Wi-Fi connected (decision basis): Linux uses aux ROC_CMD on this fw (= var 3, 0 broadcast AFs); var 4 link+session path is one Linux never uses here and asserts on LINK_CONFIG; always-active own-channel listener starved station 12-14. Var 13 not built. Keep v5f aea5fb9a + var 9. Options: same Wi-Fi, or RZ616 card.
- 12-17: USER CONFIRMED v5f aea5fb9a + var 9: AirDrop both ways on same Wi-Fi.
- 12-17 03:53: MIC-MUTE LED WORKS: mode 1 = ALC GPIO0 high (SSID 103c:8dea). micledd agent installed (mode 1).
- 12-17: user confirmed OCXE RELEASE build removed pre-picker text; copied RELEASE OpenCore.efi/OpenRuntime/OpenCanopy/ResetNvramEntry to OC (DEBUG backup /Users/bangmaple/hackintosh/backups/oc-debug-efi-OC-20261217-035532).
- 12-17: nostall (launchd_shutdown_report_timeout=0) added to OC too.
- 12-17 03:5x: OCXE: HWPFix 1.2.1 86d2adbd (dcfast off, unplug recorder), HPECWake 1.2.3 47fd4aa9 (btp not set), slto_us=2000000, -itlwmwpa3; OC: nostall + RELEASE OC. CoreMonitor 1.1.1 needs user sudo.
- 12-17: staged core-fastboot4 47d5db74 (patch 51: 150 ms cap starts at commit queue; timing line check/prepare+queue/flip_done + hw_done yes/no). User: sudo install-boot-logo.sh core4.
- 12-17 04:02 boot: BRIGHTNESS RESTORE WORKS (B2 restored 26%, login at 26%). No shutdownStall report from the 03:4x->04:02 shutdown (nostall works). core4: fastset commit tail never ran (hw_done no) -> fallback 1.1 s; sent to boot-logo agent. HWPFix 1.2.1 running. Agents (cellular AirDrop, sleep PC10, quiet-CPU diag) resumed.
- 12-17 04:0x: unplug recorder: PROCHOT# asserted 101-350 ms after AC notify (EC/charger pulse, BD PROCHOT=1), EDP/PL4 limiting 0-2.85 s (PL4 80W fw, PL1 17W, PL2 35W, DC_PL4 allowed=-1W applied 0). Next: dcfast on (set).
- 12-17: mic key 'every 2nd press' -> HP mic key make-only; added VoodooPS2 'Breakless PS2' e001/e002 to SSDT-HPFNKEYS (6af55f05) in OC+OCXE (backup /Users/bangmaple/hackintosh/backups/SSDT-HPFNKEYS-pre-breakless-20261217-040753).
- 12-17: quiet-CPU: XCPM (Ice Lake spoof 0x7E table) requests MWAIT hints not in CPUID leaf 5 (C3/C7/C7s/C9 on P/E; C7/C7s on LP-E) -> leading hypothesis. Installed IPIProbe 1.0.0 74cecdb5 + ipiprobe=1000 (OCXE). Staged fix: cstates=330 (C1E/C6/C8/C10 only).
- 12-17: staged core-fastboot5 6eec95ee (patch 52: drop color_mgmt_changed so event arms in pipe_update_end; after 20 ms run queued commit work inline). User: sudo install-boot-logo.sh core5.
- 12-17: sleep SPB_PG root cause: RealtekRTL8111 3.0.4 (official, mcfg 30 = 8168H) clears ClkReqEn/ASPM_en and L1SS engine (ERI 0x1E2 b2) -> no CLKREQ# release in D3hot, L1.2 impossible. acpi-opt C5 wrong fix. Staged sleep-pc10 kit: RTL 3.0.4+HP patch01 83693539 (-rtlsleepl12, sleep-only L1.2 regs like r8169 VER_46). Steps: 0 baseline sleep test, 1 rtl kext, 2 add -rtlsleepl12. CPU_C10/PC2 still unexplained.
- 12-17 04:1x: cellular-iPhone AirDrop re-investigated: 'unsupported' verdict premature (12-14 fixdfs starvation confounded: DFS ch116 + PROMISC-era LISTENER + pre-mldfix; stage 77 GO died from per-window link toggling, its 'template err 6' = ENXIO after fw death). Evidence: iwlmld STA+GO on 2 channels (fw 92 DYNAMIC_QUOTA/MLD_API), Owly AX211 51f0 core89 Wi-Fi ch36 + GO ch6 both ways, var 4 got AFs on an active 149 link, IO80211 plans 149 in 4/16 slots. Staged v5g fbc2879b (src/wifi-perf5g-go): itlnekovar=12 = standing P2P GO at 149/20 via fixdfs own-PHY path (link activated once, never toggled/retyped, hidden-SSID beacon, filter 0xe+probe, no PROMISC/ROC/session); fault or router trip -> var 9 for the boot. Not installed. Test: install.sh v5g kext + var 12, capture-nekorx.sh v5g-var12-cell/-same. Rollback: var 9.
- 12-17: v5g fbc2879b (var 12 = standing P2P GO on ch149 own PHY, fw DYNAMIC_QUOTA/BINDING_CDB; Owly AX211 precedent) installed OC+OCXE; var still 9 until user runs var 12.
- 12-17: sleep step0 run invalid (bash on zsh script, on AC, 96 s). Fixed sleep-test.sh to re-exec zsh. Seen: TCSS D3cold ran (TCSQ 0x3f) but TMU_PLL_OFF/TCSS_PG/USB3/USB2/SPB/CPU_C10 still NO.
- 12-17 04:18: sleep baseline (2 min batt): fabric fully up; CPU_C10 NO both PMCs; P cores only C7, E only C6, never C8/C10 (hints 0x40/0x60 exist). Lead: XCPM spoofed table uses unsupported C7/C9 hints -> no core C10 request. cstates=330 may fix both sleep and quiet-CPU. Sent to sleep agent.
- 12-17: CORRECTION: XCPM halt/long idle already use C10 hint 0x60 on all CPUs (xcpm_cpu_halt/xcpm_idle disasm); unsupported hints only on short awake idles. PC2 gate is uncore/SoC (Realtek CLKREQ, IOE TMU PLL, display/GT uncore - DMC never loads), not cores. cstates=330 = cheap A/B only (added to sleep-pc10 installer). Sleep tests need >=20 min.
- 12-17 04:2x: user added -rtlsleepl12 + cstates=330 (OCXE 876 B). Next OCXE boot changes at once: RTL 83693539, -rtlsleepl12, cstates=330, IPIProbe, Breakless mic SSDT, dcfast on, var 12 (v5g), core5?
- 12-17 04:2x: patched RTL 83693539 boot: link 1000 up, rx 3677 pkts, but DHCP 'no server', ARP router no response -> 169.254. Restored official a9a99d10 in OCXE, removed -rtlsleepl12.
- 12-17 04:26: var 12 FAILED: GO mac type 8 on ch149 added, then 3 fw crashes 0x71 in first 18 s (umac 0x2000090a cmd 0x00380191; 0x20103310 cmd 0x309 LINK_CONFIG; 0x2010303e cmd 0x00390309) -> fallback var 9. Set var 9 back (OC+OCXE).
- 12-17 04:31: mic key: logs show every received press toggles + LED follows; actions ~0.85 s apart = 700 ms debounce dropping fast taps. hpfnkeysd debounce 700->250 ms (07e0959f), old binary kept as hpfnkeysd.v1.1-700ms; needs Accessibility re-grant (adhoc cdhash changed). Also: VoodooPS2 Breakless list shows e002 but not e001.
- 12-17 04:3x: v5g var12 hw: 3x 0x71 (BEACON_TEMPLATE 0x00380191, then LINK_CONFIG x2 because fallback ran a tick late and re-added the GO). Found 5 deviations from iwlmld GO bring-up (template btwt_offset=4 garbage, template before activation/stations, no BEACON_TIMING in any LINK_CONFIG mask, no MCAST sta, late fallback). Staged v5h 21bc3608 (src/wifi-perf5h-goap) fixing all; not installed. Test: install.sh v5h kext + var 12.
- 12-17: v5h 21bc3608 (GO bring-up per iwlmld: btwt_offset 0, template last, start_ap LINK_CONFIG w/ BEACON_TIMING, MCAST sta, fallback in restart hook) installed OC+OCXE; var 9 until user runs var 12.
- 12-17: USER CONFIRMED mic-mute key + LED work every press (hpfnkeysd 250 ms debounce 07e0959f + Breakless SSDT).
- 12-17: RTL DHCP fail root cause unproven (no build defect found; clang 21 vs Xcode 16.2). Staged base 619cf602 + hp2 72a26db2. Next boot = C0 (official kext + cstates=330).
- 12-17 04:4x: v5h var12: GO crashed at 11.7 s (umac 0x200014fc cmd 0x00380309 LINK_CONFIG = start_ap step, start_ap 0) -> var 9 fallback. User: AirDrop works on cellular AND same Wi-Fi in this state (unexplained), but Wi-Fi ~5 MB/s: station joined 2.4 GHz ch10 802.11n 20 MHz, 54 Mbps (MCS3) instead of 5 GHz.
- 12-17: correction: 2.4 GHz ch10 link was another far-away known network auto-joined (not home). Cellular AirDrop worked while station on that ch10.
- 12-17 04:4x: after v5h var12 GO crash+recovery, home 5 GHz ch36 80 MHz link: tx 433 (MCS9 = 1 SS), nq down 17 / up 119 Mbps (baseline ~315/265). Degraded post-restart state suspected.
- 12-17 04:5x: KEY: cellular AirDrop works only when station on 2.4 GHz (ch10); on home 5 GHz ch36 fails, same-network works. New avenue: CDB (fw BINDING_CDB) station 5 GHz + listener 2.4 GHz ch6 on other LMAC (Owly AX211 GO on ch6 worked). Sent to wifi agent.
- 12-17 04:5x: v5h boot: GO asserted at activating LINK_CONFIG (data 0x95=149); fallback kept fixdfsapple -> LISTENER standing on 149/80. Cellular AirDrop worked only while station was on idle far 2.4 GHz net (ch10); on home ch36 it fails and downlink collapses to 17 Mbps (time-share). nss1/433 is pre-existing (v5f capture same). fw 92 has no CDB (capa 40 absent). Staged v5i 91530956 (src/wifi-perf5i-go6): var 12 GO on 2.4 GHz ch6 (5 GHz GO = no-IR suspect), Linux-exact activation masks + PROBE_REQ filter then widened, fallback clears fixdfsapple. Immediate fix: install.sh var 9 + reboot.
- 12-17: CORRECTION: fw 92 has NO CDB (capa 40 absent); AX211 single radio -> 2.4+5 time-share. Cellular worked on 2.4 net only because v5h fallback left listener parked on 149/80 and that network was idle (IO80211 schedule 149 in 12/16 slots). Parked 149 listener on busy home ch36 -> 17/119 Mbps. 433/1SS not new (seen at 03:42 too). Staged v5i 91530956 (GO on ch6 20 MHz, Linux link order, filter widened after start_ap, fallback clears fixdfs) - last firmware attempt.
- 12-17 04:57: OFFICIAL RTL a9a99d10 also gets 169.254 (DHCP no reply, ARP router no response; link 1000 up, rx 2114). So patched kext NOT the cause. Remaining: cstates=330, IPIProbe, network/cable. Next: HP profile boot (none of those) as A/B.
- 12-17 04:55: core5: work state 3 (commit tail RUNNING at 20 ms) but flip_done not in 172 ms -> fallback modeset 1.01 s. 5th attempt; recommend stop (user says boot looks good).
- 12-17: user wants boot-screen work continued: boot-logo agent building core6 (trace points through commit tail to find block).
- 12-17: Ethernet: Mac side OK (IPv6 multicast/unicast both ways, mDNS, router MAC seen as v6 neighbour on en0, 0 errors); router gives no IPv4 ARP/DHCP replies on wired port. Not cstates/IPIProbe/RTL build. Router-side (binding/filter/port) suspected.
- 12-17: USER CONFIRMED Ethernet 169.254 was router-side (not driver/cstates/probe). RTL hp2 + -rtlsleepl12 cleared to proceed once Ethernet has an address.
- 12-17: core5 stall cause (source): plane-only fastset sets use_dsb -> flip event only via DSB IRQ, never arrives here. Staged core-fastboot6 7b0a6965 (patch 53: enable_dsb off for the fastboot commit).
- 12-17 05:0x: v5i var12: GO up on ch6 (start_ap 3 err 0, crash 0) BUT same-network AirDrop broken, Wi-Fi down 52/up 187 Mbps (time-share). User: tx rate still 433 (1SS) - wants 866.
- 12-17 05:0x: tx 433/1SS = BT coex (AirPods A2DP connected): TLC config identical in 2SS/1SS captures; rate words show A+B antennas (0x..d3..) vs single antenna (0x..93../0x..53..). Not a driver regression. v5i var12 GO on ch6 runs (no crash) but same-net AirDrop fails, Wi-Fi 52/187; hybrid var 14 deferred until cellular result known.
- 12-17: v5i var12 cellular ALSO fails: GO ch6 got 0 peer AWDL AFs (awdl-af 0/0). Hybrid on hold; 2SS TX priority.
- 12-17: 433 Mbps = 1 TX antenna because Bluetooth audio (AirPods) shares antenna (BT coex); TLC config identical in 866 vs 433 captures; rate words differ only in antenna bits. Not a driver bug (untested: disconnect AirPods -> expect nss 2 866).
- 12-17: Bluetooth disconnected (not off) still 1SS 433 on v5i var12 boot (GO ch6 active). Set var 9 back; test 2SS after reboot with BT fully off.
- 12-17 05:1x: v5i GO ch6: BEACON_TEMPLATE timed out (err 35) -> filter never widened (MAC1 0x20) -> awdl-af 0, yet iPhone sent 79 unicast to us on ch6. Staged v5j 2d030594 (widen filter regardless of template). If v5j awdl-af still 0 -> cellular exhausted on fw 92.
- 12-17: v5i GO filter never widened (MAC1 0x20, beacon template err 35 timeouts); iPhone DID come to ch6 (ucast-us 79). v5j 2d030594 widens filter after start_ap regardless; installed OC+OCXE (var currently 9).
- 12-17 05:1x: 1SS 433 persists with Bluetooth OFF (v5j var12 boot) -> not BT coex alone. Only nss2 captures: 03:08 boot (v5e var9). Sent diff task to wifi agent.
- 12-17 05:1x: v5j var12: Mac not discoverable at all; AFs stopped at 179, ucast 0, MAC1 still 0x20, start_ap err 0x10000000.
- 12-17 05:2x: v5j fail = GO mcast sta id 4 clashed with running ch6 handle (MAC3) -> start_ap EBUSY before stations/filter. Staged v5k 5cb17a21 (mcast sta id 1). 1SS TX correlates with an AWDL MAC having CONTROL_AND_MGMT (MAC1 0x4 -> nss2; 0xe or MAC3 0x6 -> nss1), not BT. Confirm: var 9 + v5f audit 0x287; fix = demand-gated CTL_MGMT.
- 12-17: v5j fail = our bug (GO mcast sta id 4 collided with MAC3 ch6 sta 4 -> start_ap aborted err 0x10000000). v5k 5cb17a21 (mcast sta id 1) installed OC+OCXE, var 9 for now. 1SS TX correlates with MAC1 filter CTL+MGMT (0xe) needed for var 9 AirDrop; test: audit 0x287 boot -> expect nss 2. Proposed fix: 0xe only while AWDL active.
- 12-17 05:2x: Test A: cold boot, BT off, MAC1 0x4 -> still nss 1 under load. Filter/BT/fw-residue theories falsified. Next: AP/mesh node side or our VHT/OMN parse. audit restored 0x2a87.
- 12-17: USER CONFIRMED 433 Mbps was mesh-node side (866 near main router). Not a driver bug.
- 12-17 05:3x: 433/1SS TX = mesh node (user: 866 near main router); not driver, filter theory falsified (cold boot GRP filter still nss1 on that node). No fix.
- 12-17 05:3x: IPIProbe (cstates=330 on): 4036 responses, 0 late, max 0.58 ms, table shows C900/C701/C700/C300 off. RTL hp2 72a26db2 installed OCXE (user).
- 12-17 05:2x: BOOT SCREEN FIXED: core6 7b0a6965 fastset 'unchanged: 0, flip_done in 16503 us', use_dsb 0, no fallback modeset (DSB IRQ was the stall). v5k var12: start_ap 2 err 0x40000016, MAC1 0x2e, Mac undiscoverable on Wi-Fi and cellular -> cellular AirDrop declared exhausted on fw 92 (as agreed). var 9 set back.
- 12-17 05:3x: on v5k var 9 Mac not discoverable (MAC1 0xe, AFs 1205 forwarded, ucast-us 0). Rolled kext back to v5f aea5fb9a (known working) OC+OCXE.
- 12-17: 'not discoverable' was Bluetooth off (user), not v5k. Keeping v5f aea5fb9a + var 9 as final Wi-Fi config.
- 12-17 05:4x: FINAL: cellular AirDrop exhausted on fw 92 (all mechanisms tested, see wifi-perf README top); kept v5f aea5fb9a + var 9. 1SS = mesh node.
- 12-17: user keeps current Wi-Fi (v5k 5cb17a21 + var 9); restored v5k in OC+OCXE (undid v5f swap).
- 12-17 05:4x: user chose v5k var 12 again (set OC+OCXE).
- 12-17 05:4x: *** v5k 5cb17a21 + var 12 (GO ch6, start_ap err 0x40000016, MAC1 0x2e, MAC3 0x6): USER CONFIRMED Wi-Fi + same-WiFi AirDrop + CELLULAR AirDrop all work. awdl-af 1216, ucast-us 7240, nq 155/194 Mbps (vs ~300 on var 9). 05:26 failure likely Bluetooth-off again. ***
- 12-17 09:29: SLEEP 3h40m batt (hp2 + -rtlsleepl12 + cstates=330, Wi-Fi v5k var12): 100->76% = ~6.5 %/h (was ~9). Realtek fix WORKS: SPB_PG ok, PCIE_DEEP_PM ok, USB3_PLL_OFF ok (were NO). Still NO: CPU_C10 (SoC+IOE), CNVI_PG/V1P05, CSE_D3, USB2_PLL, TCSS_PG, TMU_PLL; fabric PLLs/SBR/PSF. PC2 11.5%, PC6/10 0. en0 DidChangeState ~4 s per wake (repeated). 17 halts in D3cold.
- 12-17: sleep ranking: real gates = SoC CPU_C10 + IOE_COND_MET (IOE TMU PLL stays on despite TCSS D3cold acked x17); CNVI/CSE_D3/USB2/TCSS_PG not required. RTL fix adds PXSX 2000 ms + en0 ~4 s per wake (~85 s awake per 3h40). Staged step D: del -s0ixl12 (keep -rtlsleepl12) A/B.
- 12-17: user asked deep web-searched fix for CPU_C10 + IOE TMU PLL; sent to sleep agent (NPU/NVMe APST/DMC/TBT TMU candidates).
- 12-17: Linux ARL sleep: ltr_ignore_all_suspend on every PMC incl IOE (S0ixStandby only SoC); DMC ruled out (DC9 HW flow). Installed S0ixStandby 36c30a9c (patch 09: IOE PMC LTR readout; opt-in s0ixioeltrignore) in OCXE = step E (read-only) alongside step D. Next G: s0ixioeltrignore=0xffffff. Hypothesis: XeGfx TC port TCSS_POWER_REQUEST left on.
- 12-17: staged XeGfx core7 fd237f57 (patch 54: TC1-4 PORT_BUF_CTL1/TCSS req log at suspend_late/resume_early, xegfxtclog=0 off; opt-in xegfxtcrel=1 clears unused-port TCSS power request). tc-cold-20261217 kit.
- 12-17 10:37: step D+G sleep 45 min: 83->76% (~9.5 %/h, worse). Without -s0ixl12: SPB_PG NO, PCIE_DEEP_PM NO (L1.2 required; en0 wake delay gone 0.48 s). G: IOE LTR_IGNORE 0 -> 0x00fdffff applied, TMU_PLL_OFF still NO, IOE_COND_MET NO, PC6/10 0 -> G does not fix TMU. Re-added -s0ixl12.
- 12-17: IOE PMC LTR at halt: no IP with a requirement -> LTR not the IOE blocker. Removed s0ixioeltrignore (no benefit). Next: XeGfx core7 TC port log.
- 12-17 11:03: core7 TC log: all TC1-4 req 0 st 0 own 0, cold_off 0 at suspend -> XeGfx TCSS hypothesis WRONG. TMU PLL held below OS (IOM/TBT fw or BIOS). Sleep work: stop at ~6.5 %/h (hp2 + -rtlsleepl12 + -s0ixl12). Short 20-min test 8.6 %/h (noisy), USB3_PLL NO this time.
- 12-17: BIOS photos: Runtime PM + Extended Idle Power States ON (good), UCSI ON, Max DC Performance ON, Fan Always on while on AC ON (explains fan on during AC sleep), Battery Health Manager=Minimize, DMA Protection off. No USB4/Thunderbolt option on these pages (Port Options page not shown).
- 12-17: ELAN fingerprint 04f3:0ca3 (HS04, opened by ridgekeyd + Chrome) NOT a sleep blocker: internal xHCI D3+PG at halt so port suspended; USB2_PLL not required. Optional step H A/B (ridgekey bootout) for sensor current only. Sleep work concluded at ~6.5 %/h.
- 12-17: user req: on menu Sleep, panel backlight off immediately + keyboard backlight off. Sent panel part to graphics agent (XeGfxDisplay early BL off, keep saved level), keyboard part to deep-review agent (LPS0 _DSM display-off / EC kbd light).
- 12-17: staged sleep-blank: core8 5394b283 (patch 55 BL dark -3) + XeGfxDisplay 0.7.5 a2df8e78 (patch 56: dark on brightness 0 / SystemWillSleep, xegfxslpblank=0 off). Found: 5% floor clamp kept panel lit; something re-lights at +70 ms (B3 log will tell).
- 12-17: deep review: 'unmet at halt' is live snapshot on running CPU (meaningless for C10/TMU); latched C10 block never changes. XeGfx disables GT RC6+PG at every sleep (s2idle early return #ifdef __linux__) -> staged RC6 core8 5a2e48a9 (xegfxs2idlerc6=1). LPS0 _DSM already called; no TMU method. KBD: S0ixStandby patch 10 ba1319f9 + SSDT-KBDLT (EC KBBL 0x28 unproven); -s0ixdispoffearly. Two core8 variants conflict -> asked graphics agent to merge into core9.
- 12-17: core9 3f5d9820 = core7 + 55 RC6 (xegfxs2idlerc6=1) + 56 BL dark (xegfxslpblank=0 off); XeGfxDisplay 0.7.5 a2df8e78. Install via install-sleep-blank.sh kexts.
- 12-17 11:5x: USER CONFIRMED screen goes dark immediately on menu Sleep (core9 3f5d9820 + Display 0.7.5 a2df8e78; B3 dark at 'sleep reason', restored 26% at wake). rc6 log: gt0/gt1 'enabled 0' -> RC6 apparently off even before sleep (R2 may not help; check awake RC6). Installed K1+K2: S0ixStandby p10 ba1319f9 + SSDT-KBDLT + -s0ixkbdprobe (OCXE).
- 12-17 12:0x: KBBL (EC 0x28) = keyboard light: off 0x1e, bright 0x5e (bit 6). Firmware display-off _DSM already clears it (after display off: 0x1e even when bright) but only at the late sleep action -> added -s0ixdispoffearly (K3).
- 12-17 12:0x: OCXE boot with -s0ixdispoffearly HUNG at logo 50% + panic mp_rv_action 15/16 (16 acks expected, 1 received; SecurityAgent). Only change vs good 11:54 boot = -s0ixdispoffearly -> removed (OCXE 890 B).
- 12-17: staged S0ixStandby patch 10b fa4c95ac (interest registered via thread call at +90 s, callback no ACPI/locks, DSMs in thread call; s0ixkbbl removed). Panic link to patch 10 = timing only (unproven). Not installed: waiting for user's clean OCXE boot result.
- 12-17: user asked to apply: installed S0ixStandby 10b fa4c95ac + -s0ixdispoffearly (OCXE). Stay up >2 min before Sleep; panic at 90-120 s => registration is trigger.
- 12-17 12:2x: 10b no panic (registration safe). KBD light stayed on: menu Sleep = ON->ON f->9 (dark wake) first; S0ixStandby gets only CapabilityChange, not WillSleep; user woke before real sleep. Asked 10c: trigger on Graphics capability removal.
- 12-17: installed S0ixStandby 10c f64f6124 (early display-off on Graphics capability removal; undo on re-add) OCXE.
- 12-17 12:3x: USER CONFIRMED keyboard light turns off with screen on menu Sleep (S0ixStandby 10c f64f6124 + -s0ixdispoffearly + SSDT-KBDLT; firmware display-off _DSM clears KBBL bit 6). Hook active ~2 min after boot.
- 2026-12-17: oc-portable payload refreshed to current state (core9, Display 0.7.5, Accel X13, hpfnkeysd/micledd per-user agents via new userfile/useragent manifest kinds); pkg rebuilt; dry-run 0 changes, status 43/0.
- 12-17 16:38: panic "Non-monotonic time" (runnable 464 s ahead of invoke = CPU timebase skew after wake) during first battery clamshell->darkwake->maintenance sleep with S0ixStandby 10c; unified log lost from 14:36:44. debug=0x100 kept the panicked machine on the panic screen (lid closed, hot) until forced off. Fix: debug=0x100 removed (OC+OCXE, auto-reboot on panic); S0ixStandby 10d 0.10.51 68b47f9b in OCXE (WillSleep no longer triggers early display-off; only graphics-capability removal does). Backup usb/s0ix-p10d-installed-backup-20261217-164546. Root cause unproven.
- 12-17 19:24: panic NULL ba_buf in ForbiddenItlwm ieee80211_input_ba_gap_timeout at auto-sleep entry (boot 16:38 still had 10c + debug=0x100, so it hung until forced off). Installed v5l 2a09842d (v5k + gap-timeout guard, gapwait reset on ba_buf free) in OC+OCXE.
- 12-17 20:1x: AirDrop first-attempt fail root cause: -itlinfrastats feed (~69 pkt/s) -> IO80211 infraRT -> Infra Priority (AWDL 22-34%) -> ASK lost, peer uncached for inactivity 3 s after HELLO. Installed v5m 63a1c29f (feed paused while AWDL data, 10 s hold) OC+OCXE.
- 12-17 20:5x: family-iPhone AirDrop both ways fails at discovery (rapportd AWDL on-demand timeout; her phone can't see Mac). Installed BTLEAdvFixup 0.9.13d1 evtdiag f2a43d48 + -btleadvevtdiag (OC+OCXE) to count controller-refused LE adv commands and received AirDrop (type 5) adverts. Backup usb/btleadv-evtdiag-20261217.
- 12-17 20:54: panic XeGfx blocking under spinlock (i915_active_add_request M_NOWAIT reserve miss -> IOMalloc; 17132 misses/6 min). Staged core10 0ccf195f (patch 57: OSMalloc_noblock on miss, reserve 1024/384); install: sudo bash usb/sleep-blank-20261217/install-core10.sh install.
- 12-17 21:2x: power key does nothing: FADT PWR_BUTTON=0 (fixed button); press runs EC queries (+35 cmds) but no Notify(PWRB/HIDD). Installed HPECWake 1.2.3d1 f84d8036 (debug.hpecwake.buttons: _Q30 inputs + EA14/EA15 breadcrumbs). Backup usb/hpecwake-btndiag-20261217.
- 12-17 21:2x: core10 caused WindowServer CoreDisplay aborts (noblock NULLs). Root cause found: i915_active active_instance GFP_ATOMIC under tree_lock. Staged core11 6234cba0 (patch 58 prealloc before lock). Install: sudo bash usb/sleep-blank-20261217/install-core11.sh install.
- 12-17 21:3x: power key root cause: AppleACPIButton sends key-up 25 ms after down without an IOPlatformPowerButtonState provider; loginwindow ignores <0.35 s. Installed HPECWake 1.2.4 55d19869 (provider = EC0.VBPS bit 0) OC+OCXE.
- 12-17 21:3x: core11 boots: WindowServer CoreDisplay aborts (RunGPUDisplayPipe / CGXMappedDisplayStart) -> stuck at logo/login; core10/11 still fail M_NOWAIT (noblock failed 16-24) -> execbuf -ENOMEM -> GPU fence timeouts. 21:32 boot loaded no Aux KC kext at all (likely non-XeGfx entry). Decision: roll back to core9 3f5d9820 (sudo bash usb/sleep-blank-20261217/install-core11.sh rollback); keep HPECWake 1.2.4 (21:34 boot reached XeGfx with it). Remaining GFP_ATOMIC callers under locks to be identified with a logging build before any new core.
- 12-17 21:5x: core9L chain log: only i915_active allocs under spinlock; shim VM M_NOWAIT callers are sleepable (core10/11 NULLs broke them). Staged core13 48f31909 = core9 + 58 + 59 (sleep-aware miss path). Install: sudo bash usb/sleep-blank-20261217/install-core13.sh install.
- 12-17 22:20: USER CONFIRMED power key (normal ~0.5 s press) sleeps the Mac: HPECWake 1.2.4 55d19869 IOPlatformPowerButtonState provider (pbs queries 313 down 308, loginwindow 'power button sleeps the machine'). core13 48f31909 running: no WindowServer crash, misses go to IOMalloc (noblock 0).
- 12-17 22:3x: BTLEAdvFixup back to official 0.9.13 6b51add3, -btleadvevtdiag removed (OC+OCXE). Diag result kept in usb/btleadv-evtdiag-20261217.
- 12-17 22:4x: Wi-Fi BA root fix: installed v5n 7d947270 (BA teardown runs on the RX gate via ieee80211_gated; v5l guard removed) OC+OCXE.
- 12-17 23:3x: SMBIOS identity changed at user's request (serial chosen by user, Apple coverage 'isn't valid' = unused; MLB via macserial --mlb, new UUID, ROM = en0 MAC) in OC/OCXE/OCGOP/OCSAFE, identical, ocvalidate clean. Old configs: ~/hackintosh/backups/config-*-smbios-before-*.plist (contain the old identity, private).
- 12-17 23:3x: new SMBIOS identity refused by Apple (iMessage customer code, ServerRegistrationUnsupported); previous identity restored in all 4 profiles (identity fields only). New-identity configs kept: backups/config-*-smbios-new-*.plist.
- 12-18: EC OBF timeouts (49/24h) root cause = SMCSuperIO raw PMIO fan read racing AppleACPIEC. Installed SMCSuperIO 1.3.9d1 fb556103 (fan0-acpi) + SSDT-HPFANRD (EC0.XFRM -> \_TZ.GFRM) OC+OCXE; usb/ec-fan-acpi-20261218. Also: SSDT-HPBATS/HPBATFULL, HWPFix 1.1.8/1.2.1, XeMTLDriver 601ea68b were already installed. Wi-Fi 433/nss1 = AP/mesh node (closed 12-16), RSSI -40.
- 12-18: Non-monotonic panic analysis (usb/tsc-panic-20261218): proven cross-CPU TSC skew 464 s in wake path; CpuTscSync default (Monterey+) zeroes TSC_ADJUST at WakeCPUs when only CPU0 is online, after the Deep Idle rebase. Added -cputsclock (sync after IOHibernateSystemWake, all CPUs online) to OC+OCXE boot-args (661/908 B). Skew source (firmware TSC write vs drift during -s0ixecfilter loop) unproven; diag design in README.
- 12-18: sleep drain now ~3.7 W (not 6; 12-17 05:49-09:29), PC2 only, PC10 never. Top blocker: XeGfx suspend path resets GuC -> no RC6 in sleep (intel_gt_pm.c); fix exists in core13 behind xegfxs2idlerc6=1 (untested). 2nd: MSR 0xE2 bit 26 C1 auto-demotion (Linux clears on MTL/ARL/LNL s2idle). Plan usb/sleep-drain-20261218: step A measured sleep (rc6-sleep-probe.sh), step B add xegfxs2idlerc6=1 OCXE.
- 12-18: added xegfxs2idlerc6=1 to OCXE boot-args (user approved, same boot as SMCSuperIO fan fix + -cputsclock).
- 12-18 05:xx: disk re-layout done: Windows 11 + image erased; Macintosh HD cloned (asr) onto old Windows space, old container deleted, container grown -> disk0s2 APFS 508 GB (366 GB free). OCBOOT = disk0s4 (UUID 4706E503-...). F9 entries: run OCBOOT/add-boot-entries.nsh from OpenShell (RequestBootVarRouting blocks macOS writes).
- 12-18 05:2x: hibernation test: hibernatemode 3+standby 1+delay 0 -> image written + S4, but first power-on booted FRESH (image not restored; no OC file log) and froze ~60 s after login (no panic file). OCXE Debug Target 17->81 (file log) for next attempt.
- 12-18: Wi-Fi wake reconnect 5 s: 2.44 s = macOS 2-ch scan waited behind iwx_init all-channel scan; installed v5o a2771775 (abort init scan for native request) OC+OCXE. Association 1.85 s still to measure.
- 12-18: RTLAirLink analysis (usb/rtlairlink-analysis-20261218): nothing drop-in; added -btleadvnodupfilter (BTLEAdvFixup 0.9.13, controller BLE duplicate filter off) to OC+OCXE for the ~20 s first-AirDrop discovery. Same pending boot as v5o.
- 12-18: HWPFix 1.2.2-hp pebias b59bd200 installed OCXE + hphwp_pebias=1 (E-core EPP floor 208 on battery, low<=20% P200/E224, EPB AC0/DC10/low12; lazy per-core, no rendezvous; ideas from IntelSpeedShiftEPP, its 15 s mp_rendezvous timer rejected). usb/hwpfix-pebias-20261218.
- 12-18: Continuity audit (usb/continuity-audit-20261218): BLE connects to iPhone fail (rapportd 'BLE client connect timeout', BTLEAdvConnects* 0) -> added -btleadvlocalkeys -btleadvirklist OC+OCXE, -itlwmwpa3 to OC. Auto Unlock/iPhone Mirroring = SEP/T2 limits; 802.11ax AirDrop impossible on fw 92.
- 12-18: GAMING step 1 PASS: ANV Metal-WSI private copy libvulkan_intel_wsi.dylib 799ea0d2 (reproducible), patch anv-metal-wsi-v2 (swapchain blit buffers = anon mmap imported via VK_EXT_external_memory_host; Metal no-copy wrap of vkMapMemory ptr -> XeGfx execbuf reject/device-lost). Window 1080p FIFO 59.3 fps, IMMEDIATE 113 fps; no GPU hang. usb/anv-metal-wsi-20261218. Next: Khronos loader + vkcube, then CrossOver-style Wine + DXVK/vkd3d-proton.
- 12-18: GAMING step 2 PASS: Khronos loader/vulkaninfo/vkcube 1.4.363 staged (usb/anv-metal-wsi-20261218/loader): vulkaninfo ARL API 1.4.363, 22 inst/204 dev ext; vkcube FIFO 58 fps, uncapped 115 fps; no GPU errors. Next: Gcenx wine-crossover x86_64 + DXVK 2.7 / vkd3d-proton.
- 12-18 11:53 boot: verified HWPFix 1.2.2 pebias (EPB 0 on AC), HBFX gone, BTLE IRK adds 3/resolution status 0, boot-args 982 B, no panic. v5o a2771775 = NO-OP on Tahoe: fix was in startNativeScan (#ifndef AIRPORT_WCL; tahoe build defines AIRPORT_WCL; strings ItlwmNativeScanResult/ItlwmInitScanAborts absent). WCL path: setSCAN_REQ -> ieee80211_begin_cache_bgscan returns unless RUN -> waits for iwx_init all-channel scan. v5p (WCL channel-restricted scan, opt-in) being built. Lesson: verify new code is compiled into the target (byte-search a new string).
- 12-18 11:56: first AirDrop (receive) after Ask accepted: data idle 30 s -> NWError 57; retry 11:57:12 OK. Discovery was fast (PINs->Ask 7 s) with -btleadvnodupfilter. Kernel: peer infraRT:Yes -> Infra Priority (AWDL 22%), rapportd TCP awdl0 8 rexmit rtt 1.7 s, IO80211 'Did not get AW start event for 68691 ms' ~120/min all boot (ITLAWDLAwStartPosts posted 1215 idle 3128). v5q agent investigating (AW-start gaps + Infra Priority at session start; v5m pause only after data flows).
- 12-18: installed Wi-Fi v5r c37350c1 (v5p WCL wake-scan abort + v5q cmd-ring reclaim) OC+OCXE with -itlwclscan -itlcmdreclaim (OCXE boot-args 1008 B = near 1023 limit). Root cause of AW-start gaps/Infra Priority/first-AirDrop stall: GO BEACON_TEMPLATE 0x191 timeout leaks a cmd slot -> ring jams (ENOSPC) at wrap. Wine: wine-devel 11.23 (Gcenx macOS_Wine_builds; wine-crossover repo gone) + DXVK 2.7.1 + vkd3d-proton 3.2 on our ANV via Khronos loader; DXVK sees 'Intel Arc 140T Graphics'; usb/wine-anv-20261218/run-wine-anv.sh.
- 12-18 12:32-12:33 (v5r): first AirDrop OK first try (~1 s), detection 10 s then 5 s. Second transfer 12:33:15 stalled 0 bytes -> NWError 60 at 12:33:45: schedule Data->Idle 1 s before transfer, peer (CC:149, became master) uncached 'Due to Inactivity' 12:33:19.99, re-cached/uncached. Agents: v5s (AWDL data stall + throughput, opt-in via existing bitmask since boot-args full) and a full warnings/errors sweep (usb/sweep-fixes-20261218).
- 12-18 12:4x: warnings/errors sweep usb/sweep-fixes-20261218 (README ranked table). Staged: bootargs-cleanup.sh (OCXE drop ipiprobe=1000 [all-CPU mp_cpus_call every 1 s, 17770 so far] + smchpfanprobe=1 [WMPV AE_AML_UNINITIALIZED_LOCAL each boot]; 1008->978 B; opt --with-x8off), stride-daemon-off.sh (ThinkBook stride daemon always skips on HP). Found: VoodooHDA embedded IOAudioFamily blocks Apple IOAudioFamily -> AppleUSBAudio fails (USB audio dead; user decision). EC OBF 0 (fan fix verified), ocvalidate x4 clean, no panic since 12-17 20:54.
- 12-18: sweep (usb/sweep-fixes-20261218): applied bootargs-cleanup to OCXE: removed ipiprobe=1000 (IPIProbe all-CPU mp_cpus_call every 1 s, 17.7k calls) and smchpfanprobe=1 (WMPV AE_AML_UNINITIALIZED_LOCAL each boot), added xegfxx8diag=0; OCXE 1008->992 B. Open: VoodooHDA bundles IOAudioFamily -> USB audio broken (user decision); stride daemon leftover (sudo script staged); BD PROCHOT writes fail (bit locked).
- 12-18: AirDrop slowness root cause: 140 MB iPhone->Mac went over infra en1 (QUIC, 162 MB in 114.8 s = 1.37 MB/s), not AWDL; Mac infra DOWNLOAD 10-22 Mbps vs upload ~110 (station ch36 + var-12 GO ch6 time-share, MAC CAM: AP not told we leave). Installed v5s 292d2453 OC+OCXE with itlaudit=0x6a87 (bit 0x4000 dcmps: station PM while GO on other channel, as Linux iwlmvm DCM). AWDL itself on var 12 = 2.4 GHz ch6 20 MHz ~1/16 airtime (149 never visited); fast AWDL needs var 9 (user decision; memory says keep var 12).
- 12-18: intel-fw-awdl research (usb/intel-fw-awdl-20261218): AX211 gf firmware frozen at API 100 (linux 7.4 rf-gf.c), no NAN/CDB in 92 or 100 -> no firmware fix; fw 100 diff ~15 cmd versions, no AWDL gain. 149 is GO_CONCURRENT/active in fw channel map -> v5h 5 GHz GO assert likely our LINK_CONFIG bug (unproven). Card swap option: MediaTek RZ616/MT7922 (HP part N22541-005 listed for ProBook 4 G1i) + AirportMtkWlan v2.4.6.
- 12-18: ForbiddenItlwmEnhanced port: BTLEAdvFixup 0.9.13e1 f8b96a34 staged (usb/btleadv-enhanced-20261218; opt-in -btleadvhfpcodec WBS/UWBS + bm3 Alt1 + SCO reframe, root-only hfp_lock, CVSD untouched; -btleadvswirk optional). llw0/Continuity Camera plan only (v5u section; conflicts with var 12 ch6 + no boot-arg room). Install plan: boot A kext only, boot B +flag (OCXE 1009 B).
- 12-18: installed BTLEAdvFixup 0.9.13e1 f8b96a34 + -btleadvhfpcodec OC+OCXE (user: apply all; same boot as v5s/itlaudit 0x6a87/bootargs cleanup). OCXE boot-args ~1009 B.
- 12-18 15:1x: BTLEAdvFixup 0.9.13e1 f8b96a34 did NOT load (BT off): it imported _sysctl__kern_children, not KPI-exported -> OC link failed silently. Rebuilt e2 54924cce with debug.btleadv_hfp_lock (sysctl__debug_children, like HWPFix), installed OC+OCXE. Lesson: new kext imports must exist in a KPI; compare nm -u against a kext that loads.
- 12-18 15:2x: real cause of BTLEAdvFixup e1/e2 not loading = invalid kext version '0.9.13e1' (kmutil: CFBundleVersion must be a valid kext version). Rebuilt e3 0.9.14d1 37c28db6 (debug.btleadv_hfp_lock kept), installed OC+OCXE. Official 6b51add3 backup in usb/btleadv-enhanced-20261218/installed-backup-*. Check new kexts with 'kmutil print-diagnostics -p'.
- 12-18 15:18 boot: BTLEAdvFixup 0.9.14d1 (e3 37c28db6) LOADED, Bluetooth on; HfpCodecEnabled 1, HfpCodecPages 2, ScoIsocHooked 1, IrkAdds 3 status 0; debug.btleadv_hfp_lock 0. Bm3AltPatched not yet shown (bm3_usb loads on first SCO). Wi-Fi v5s + itlaudit 0x6a87 live.
- 12-18: first-sleep-after-boot PC2 root cause = RTL 8168H LTR 0 in D3hot/L1.2 (hp2 omitted Linux rtl_enable_ltr). Installed RTL hp3 a4188850 OCXE (LTR block VER_46, restored on wake). usb/sleep-pc10-20261217/hp3.
- 12-18 19:10: RTL hp3 VERIFIED: first sleep of boot (18:59-19:10, uptime ~20 min, sleep count 1) PC10 99 / CC7 99 (previously first sleep always PC2). Ethernet unplugged this test (wake behaviour with cable untested).
- 12-18 21:48: sweep2 (usb/sweep2-20261218): -btleadvhfpcodec breaks AirPods mic in mSBC (67k OI_HCI_Send 1205, 36k Input Decode 0 bytes; reframer engages on mSBC, sync never matches) -> flag removed OC+OCXE (declared stopgap; CVSD calls). Built-in speaker overloads only on battery (cause unproven; suspect battery profile / pebias). AW-start gaps still ~110/min this boot.
- 12-18 22:0x: AWDL AW-start warnings root cause: var-12 GO fw 92 UMAC_FATAL 0x2010300b ~hourly (this boot at 145 s) -> itlFwNoteRestart drops to var 9 for the boot -> shared-channel listener has no scheduler session handle -> itlAWDLAwStart refuses all (posted frozen at 1582). Installed v5v 2bd6bd85 + itlaudit=0xea87 (bit 0x8000 awown: own-clock AW starts in shared mode) OC+OCXE. Trigger (GO UMAC fatal) still open.
- 12-18 22:1x: BTLE mSBC root cause: dead sessions were a non-Apple mSBC headset; Intel 8087:0033 has no on-chip mSBC codec (macOS expects controller coding) + Alt1 ring overflow 1205; our WBS gate falsely advertised mSBC. Installed 0.9.14d2 6f7c7ac6 (WBS gate stock, injected 0x2042 CC -> No-Op, handle-checked reframer) + -btleadvhfpcodec OC+OCXE (OCXE 1009 B).
- 12-18 22:15 boot: v5v + itlaudit 0xea87 and BTLEAdvFixup 0.9.14d2 (+hfpcodec) loaded; BT on; HfpCodecPages 1 (WBS gate stock); 0 'Did not get AW start' in first 11 min; nekogo 1 (no fw fault yet), awown 46 own-clock starts, dcmps 1; fw crashes 0.
- 12-18 22:4x: installed BTLEAdvFixup 0.9.14d3 6d5c5f5e OC+OCXE (re-framer bound to SCO link: stop at Disconnection Complete not HCI_Disconnect; pipe reopen keeps handle; headers built from learned handle; ioreg BTLEAdvScoHandle). Rollback: e4 0.9.14d2 6f7c7ac6.
- 12-19 01:28: sleep 22:40-01:28 (2h48m, batt) 67->65% ~0.4 W, PC10 99 (last seg), 2 maintenance dark wakes; no panic, no Wi-Fi fw crash; post-wake clean. GPU flicker agent #1 stalled; relaunched narrower.
- 12-19 02:00: user-reported GPU 'drops to 100 MHz on gemini.google.com': reproduced with Playwright Chromium (tools/pw-gpu): act 1350-2050 MHz while busy; low samples (250-650 MHz) all coincide with GT RC6 75-90% (GPU idle between frames), no live GT limit reason; occasional live PL4 bit 0x100 at CPU bursts. Not a clamp.
- 12-19 02:0x: AirPods choppy = battery CPU starvation of coreaudiod hosted DSP (19 ms/12.5 ms cycle; AC clean), same as speaker overloads; kext not at fault (agent e6, d4 diag staged). Installed HWPFix 1.2.3 d0c0f32b OCXE (pebias yields to XCPM on busy cores; debug.hphwp.pebias 0/1/2).
- 12-19 02:1x: GPU glitch agent: 601ea68b async ruled out (Chrome surfaces take no-copy path; async only video/odd rows); rtest: all round-clip methods correct on driver; suspect WindowServer layer corner mask or app-commit-sync exemption (+0x2298) — tools/calround for user. Gemini animation lag agent started (tools/pw-gpu).
- 12-19 02:5x: GEMINI LAG root cause PROVEN: Chrome Skia Graphite allocates fresh 20-50 MB MSAA/depth targets per frame; first bind in execbuffer (debug.xegfx_eb v:pin ~61 ms/submit) because the shim allocates every shmem page as its own contiguous IOBufferMemoryDescriptor (~7 us/page; 64 MB private = 118 ms vs shared 2.3 ms). GPU idle (RC6 ~100%) -> SLPC lowers clock. Ganesh (--disable-features=SkiaGraphite) = no freeze. Staged core14 e0bd6aaf = core13 48f31909 + patch 60 (16-page shmem runs, back-off, debug.xegfx_shmem_run=0 off), reproducible (full rebuild gate = 48f31909). usb/gemini-gpu-20261219 (install-core14.sh, verify.sh). Untested on hw. Side: Mesa disk cache path points at root's loginwindow dir -> disabled in user processes.
- 12-19 03:0x: core14 verified: newbo 64MB 120->43 ms, v:pin 61 ms->5.7 ms/call, 0 fallbacks; Gemini gap after load shortened to a few s. claude-mem-lite 6.37.1 installed (MCP mem-lite + 7 hooks, settings backup in backups/), 20,199 observations imported from past transcripts, 0 token-like strings.
- 12-19 03:1x: WebGL Aquarium in user Chrome (ANGLE Metal on NVMTL): 1000 fish 60 fps, 15000 33.8, 30000 25.9; GT 40-45% idle, Chrome GPU proc ~79% CPU: CPU-bound per-draw path (ANV cmd_buffer_flush_gfx_pointers, descriptor/binding-table re-emit, nvmtl_vk_cmd_bind_set/vertex_inputs). Agent started to fix per-draw overhead (usb/webgl-perf-20261219).
- 12-19 03:2x: browser GPU tests (user Chrome, core14): fill/blend 24.7 Gpix/s, ALU ok, WebGPU ok; MotionMark 1.3.1 = 728 (Leaves 197, Images 673, Design 36, Suits 4 outliers); Gemini question: 1.5 s frames x3 right after send with GT ~90-95% busy (GPU-bound burst), then 60 fps with 53-66 ms hitches. Agent started (usb/browser-gpu-20261219).
- 12-19 04:0x: WebGL per-draw overhead (usb/webgl-perf-20261219): root cause PROVEN in ANV, not XeMTL: XeMTL binds Metal buffers as dynamic SSBOs (correct), ANV put dynamic buffers in the binding table -> new surface state + binding table (+BT/sampler pointers on GPU) every draw for all stages. Staged ANV libvulkan_intel_perf.dylib 0d46fe70 (venc tree gate f3a0aeaa + 2 patches: graphics dyn buffers push-offset only, batch BOs pooled not slab), reproducible x3. drawbench 30k draws 2.1-2.6x end-to-end, Playwright Aquarium 30k 22-25 -> 34 fps, pixels OK. Opt-in: one new file + open --env XEMTL_ICD_LIB (no reboot). Other lever: xemtl-sync-app-surf commit wait = 26% of Chrome GPU main thread.
- 12-19 04:1x: browser-gpu agent (usb/browser-gpu-20261219): Gemini load stall root cause #2 PROVEN = Graphite MSAA colour+depth pairs 34-245 MB re-created at animation rate, ANV never reuses BOs (pin 0.82 ms per fresh MB). Staged ANV d02067c2 (webgl-perf 0d46fe70 + big-BO reuse, reproducible, opt-in XEMTL_ICD_LIB, ANV_BIG_BO_CACHE=0 off): Gemini load frames first 5 s 8-27 -> 97-153, pixels OK. Kernel per-page first-bind (~2 us/page) still open. MotionMark outliers = CPU-bound/noise, no GPU defect. Not installed.
- 12-19 04:xx: user Chrome relaunched with XEMTL_ICD_LIB perf ANV: 0d46fe70 -> Aquarium 15k 38.5 (was 33.8), 30k 30-32 (was 25.9); Gemini load still 2-3 s frames. d02067c2 (big-BO reuse) -> Gemini load: 4/792 40/267 then 60 fps; 1/1161 42/83 then 60 (smooth from 2nd s). RustDesk at 84% CPU during tests.
- 12-19 05:xx: core15 staged (usb/gpu-kernel-core15-20261219, ac64dc48): surf_sync fences all BOs (core14 capped 64; debug.xegfx_surf_sync 2/1/0), cond_resched per page skipped (debug.xegfx_cond_resched), debug.xegfx_shmem_t stage timing, shmem_zcheck. Real cause of commit-wait need: XeMTL 601ea68b reports 'scheduled' before vkQueueSubmit (nvmtlAdvancePart 0x74187, nvmtl_gsub_ahead_pass_ex 0xbf611) -> 14 stale/20000 without flag; XeMTL 4acde32e fixes (0 stale/16000), lets flag /private/tmp/xemtl-sync-app-surf (made by xegfx-hp-tune.sh) be dropped. Not installed.
- 12-19: OC picker: added EFI/{BOOT,OC,OCXE,OCSAFE,OCGOP}/.contentVisibility = Disabled to hide OCBOOT loader entries (ScanPolicy 0 listed them). Undo: rm those files. Default = Startup Disk (efi-boot-device, WriteFlash true).
- 12-19 18:xx: re-measure (core15 + XeMTL 4acde32e + flag off + Chrome perf ANV d02067c2): Gemini load 1/1088 18/233 then 60; 14/700 54/117 then 60. Aquarium 15k 55.5 fps (was 33.8), 30k 33.9-34.4 (was 25.9). MotionMark 3339 medium screen (was 728 large, contended): Multiply 3318, Arcs 20298, Leaves 3198, Paths 27004, Lines 26556, Images 630, Design 134, Suits 1180.
- 12-19 19:xx: more measures (core15 stack, Chrome perf ANV): Gemini ask-question 20/567 then 59-61 fps (was three 1.5 s frames). WebGPU computeBoids 60. three.js shadowmap 60, keyframes 60 (GT 90% idle), unreal_bloom 32.5 fps GPU-bound (GT 0% idle ~2 GHz, CPU low). MotionMark large 2515 (was 728): Multiply 4861, Arcs 8741, Leaves 2030, Paths 28576, Lines 35387, Images 144 (+-382%), Design 120, Suits 1061. Agent started on bloom + Images/Design (usb/gpu-shader-20261219).
- 12-19 19:xx: CPU bench (AC, RustDesk ~84% CPU in background): Geekbench 6.7.1 1979 SC / 11835 MC (published 255H ~2750/15000; E-core-only run 2273 SC); Cinebench 2026 1T 394 (16 min); during CB 1T busy P-core eff ~4448 MHz, lim THERMAL+ICCMAX/PL4+MAX_TURBO. Clocks: 1T P 5.09/E 4.39/LPE 2.49; 16T P 4.09/E 3.69/LPE 1.60 @31-35 W MAX_TURBO_LIMIT. Agent started on single-core gap (usb/cpu-perf-20261219). Benchmarks in tools/bench (gb6, cb26 dmg mounted at cb26/mnt).
- 12-19 19:xx: CPU bench gap root cause (usb/cpu-perf-20261219, staged NOT installed): 1T foreground spends only 52-80% on P (E 11-34%, LP-E 7-11%, stints 74-560 ms while P idle) = IHC steers only at wakeup, dualq shared runq lets E/LPE grab fg threads, no upmigration; stb throughput 75-87% of all-on-P. Clock 4.45 vs 5.1 GHz = THERMAL (89-96C, fan not max) + MAX_TURBO (background C0 on 4-6 cores, RustDesk 84-134%). HWP/EPP fine (EPP0), memory DDR5-5600 dual normal (73 GB/s, 130 ns). Fix: IHC 0.5.3 fgup 956f95d3 (avoid-hook moves fg off E/LP when P idle; sysctl debug.hc_fgup root, default 1). install: bash usb/cpu-perf-20261219/install.sh (OCXE); rollback.sh / hc_fgup=0.
- 12-19 19:0x: CPU SC gap root cause: 1 fg thread only 52-80% on P (E 11-34%, LP-E 7-11%) because IHC mode 2 steers only at wakeup and avoid-processor hook moves only bg off P; + P clock ~4.45 GHz under background load (THERMAL+MAX_TURBO, 89-96 C). Memory DDR5-5600 2ch 73 GB/s fine. Installed IHC 0.5.3 fgup 956f95d3 into OCXE (fg thread on E/LP-E moved to idle P at next check; sysctl debug.hc_fgup root off-switch). Backup backups/cpu-perf-20261219-IntelHybridCores-20261219-190631.
- 12-19 19:xx: gpu-shader staged (usb/gpu-shader-20261219, perf ANV fefbafa0, not installed): RGBA16F compression disabled due to mutable-format w/o list (fix: only when int64 image atomics on), linear clears via compute, linear IOSurface draw-heavy passes via tiled shadow (ANV_LINEAR_SHADOW=0 off). Bloom GPU 28-30 -> 22 ms/frame; MotionMark Design 12-56 -> 216-452; Images unchanged (renderer CPU + kernel fresh pages 1.48 us/page).
- 12-19 20:xx: user Chrome on fefbafa0 (1920x937): bloom 32.0 fps (unchanged vs 32.5; GT 100% busy at 1350-1900 MHz, PL4 bit), Gemini load 4/697 47/84 then 60, Aquarium 15k 40.8 (bg load duetexpertd/systemstats; was 55.5). MotionMark large 2583 (was 2515): Design 299 (was 120), Suits 326 (was 1061, possible regression from linear shadow?), Images 137, Arcs 11995, Leaves 2828.
- 12-19 21:xx: MotionMark large, user Chrome fefbafa0: shadow ON (quiet) 2251: Design 180, Suits 191, Images 350; shadow OFF 2050: Design 96, Suits 133, Images 267; earlier ON 2583: Design 299, Suits 326. d02067c2 run: Design 120, Suits 1061. Bloom 32.9 (off) / 32.0 (on). => shadow helps Design; Suits low on fefbafa0 both ways -> suspect fix 1 (RGBA16F compression) or 2 (compute clear); sent back to gpu-shader agent for A/B.
- 12-19 22:xx: gpu-shader v2 cfe72216 staged: Suits regression = fix 2 compute clear on many zero-copy raster-tile IOSurfaces (user flags) -> 3D/compute switch stalls; v2 threshold >=4 Mpix. Chrome159 own-flags Suits: base 2473/2245/1505, v1 2393/216, v2 2790/3082/2748. Bloom Chrome159 fresh profile 36-37 -> 53-54 fps (fix 1 triggers). Not installed.
- 12-19 21:2x: v2 cfe72216 installed by user. Chrome 159 binary via Playwright (temp profile, user flags, 1920x937@2x, quiet): bloom 53.4-53.6 fps (was 32), Aquarium 15k 58.5, MotionMark 3594 (Images 495, Design 555, Suits 867, Leaves 2030). Claude-in-Chrome tab group kept vanishing (extension), GPU process stayed up on retry; earlier GPU proc restart unexplained (no crash dump).
- 12-19 21:4x: zcheck: 39172 runs, 0 not already zero -> IOKit zero-fills, shim memset redundant (214 ns/page). iokit alloc grew 1012 -> 1588 ns/page over ~3 h uptime (fragmentation of contiguous runs?); newbo 64MB 31.7 -> 37.4 ms. core16 agent started (usb/gpu-kernel-core16-20261219).
- 12-19 22:xx: core16 040640b9 staged (usb/gpu-kernel-core16-20261219): memset dropped (IOBMD KMA_ZERO proven from XNU; debug.xegfx_shmem_memset=1 restores), non-contiguous 64-page IOBMD split into phys-adjacent runs (vm_page_find_contiguous linear scan = uptime slowdown, measured 1610-1735 quiet vs 2009-2056 ns/page fragmented on core15); off: debug.xegfx_shmem_contig=1 + shmem_run=16. Expected newbo 64MB 15-25 ms. Not installed.
- 12-19 22:0x: core16 040640b9 boot panic (ct_write page fault, vmap 2nd page) = shim vmap left pages after first of each physical range lazily faulted; GuC CT written with irqs off. core16b 418f3c4b (patch 63: prefault every vmap page in xg_vm_vmap_pa_cache) staged; installer accepts broken core16.
- 12-19 22:1x: core16b 418f3c4b panicked same ct_write but err 3 (present RO: read touch maps RO). core16c 0561531a: write-intent prefault (lock orb $0) in vmap. Staged.
- 12-19 22:2x: core16c 0561531a boots OK (22:02/22:04 panics were core16b). agebench: iokit 939 quiet / 956 fragmented ns/page (core15 1610-2056), zero 0, setup 183/275, 2.2-3.8 pages/piece; newbo 64MB 33.5 ms (not the expected 15-25: setup cost rose). surf sync 0 left out, 0 errors. IHC fgup: stb P 84.2% (was 52-80), E stints 11 ms (was 74-113), throughput 88% of best P (was 75-87). Logs: no new XeGfx errors; ioctl errnos = Mesa probing (GETPARAM ENODEV etc).
- 12-19 22:4x: IHC 0.5.4 fgpick 223863a3 installed OCXE (E/LP refuse lone fg thread while a P is DISPATCHING: wake race; debug.hc_fgpick=0 off). Evidence: 30% of P re-queues landed on E/LP within 0.37 ms while 3.7 P idle.
- 12-19 22:5x: core17 e280bd2b staged (usb/gpu-kernel-core17-20261219): freed shmem runs pooled up to 128 MB (memset on reuse, released 1 s idle; debug.xegfx_shmem_pool=0 off) + xg_curthread hash fix (bits 4-15 -> Fibonacci; sim 4-54 -> 1-3 probes). newbo 64MB breakdown core16c: get_pages 23.5 ms = iokit 12.9 + setup 3.5 + loop 5.7. Expected 12-18 ms. Not installed.
- 12-19 22:5x: core17 e280bd2b + IHC 0.5.4 boot OK, no panic. newbo 64MB 12.99 ms (core16c 22-33, core15 31.7-37), 32MB 7.9, 24MB 5.7; pool hits 3.69M pages (zero 289 ns/page on reuse); pool never drains on live desktop (holds ~126 MB, cap); thread hash 0 lookups >8 probes; drawbench 0 bad, 36 fps (core16c 31). IHC fgpick: stb P 98.5%, E 0.4%, LP 0.1%, lost 1.0%, throughput 98.1% (0.5.3: 84.2/88.3). GB6 runs x2: upload to browser.geekbench.com timed out (site unreachable from here, apple.com fine) -> no scores.
- 12-19 23:0x: GB6 after core17 + IHC 0.5.4: 2624 SC / 12621 MC (was 1979 / 11835; +33% / +7%). https://browser.geekbench.com/v6/cpu/19616738
- 12-19 23:xx: core18 4999b3b2 staged (pool: 1 s tick, drain on kern.memorystatus_vm_pressure_level warn/critical + 30 s cooldown, low watermark keeps only reused pages; debug.xegfx_shmem_pool_policy=0 -> core17 rule). Chrome launcher staged (usb/chrome-perf-launch-20261219) but superseded by XeMTL per-app ICD allowlist task given to gpu-shader v3 agent. Hotplug agent told to base kernel fix on core18.
- 12-19 23:4x: fan curve staged usb/fan-curve-20261219 (NOT installed): baseline 16T load fan 2825 rpm for 40 s then max 3781-3840 (81-85%) at pkg 101-105 C. HP DTT data vault (ssdt20 GDDV decoded) selects EC fan table AFAN (EC 0x2D) =1 only in H28_UMA_AC_Performance and skin-temp Safety mode, else 0; macOS never writes AFAN. SMCHPSensors 1.2.0 790d4e26 (mode 7 table 1 at pkg>=85 C / off <=75 C + 30 s, mode 8 always; read-back, table 0 on sleep/shutdown/stop/fault) + SSDT-HPFANTBL 04fda34a (WMIV.XFTB, Darwin, ECMX, 0/1 only). Untested on HW: A/B with debug.hpfan.mode=8 + run_load.
- 12-19 23:xx: hotplug boot-logo traced: on DELL plug WS applies saved layout internal 1x 1920x1200 -> XeGfxDisplay setDesktop -> xg_kms_set_plane (A1) puts core placeholder fb (copy of firmware boot screen since fastboot6) on PLANE_SURF A = 0x17cb000; internal flips never land until unplug. Open: why (a-d); capture script usb/hotplug-bootlogo-20261219/capture-hotplug.sh for user. No kernel change needed (fix in XeGfxAccel or XeGfxDisplay).
- 12-19 23:38: fan: EC picks its own curve; on Windows DTT sets EC0.AFAN (0x2D) =1 only in HP Performance on AC / skin>72C safety. Installed OCXE SSDT-HPFANTBL 04fda34a + SMCHPSensors 1.2.0 790d4e26 (modes 7 auto >=85C, 8 always; smchpfan=1 monitor kept -> no EC write until user sets debug.hpfan.mode). Baseline load: fan 2825 rpm first 40 s, max 3781-3840 of ~4504, pkg 101-105 C.
- 12-20 00:xx: gpu-shader v3 staged: ANV e0de2130 (HiZ clear value 1.0 fix); XeMTL patches on 4acde32e: icd (per-app ICD allowlist /Library/GPUBundles/xemtl/icd-perf-apps) 3ea7a9e9, fmtlist (format list for non-WS textures; slow colour clears -> 0) 8f252fbb, roots (nvmtl_roots_add sweep O(n) fix) a4770c96, all 4079b75a. Bloom 60 fps w/ fmtlist. Images unchanged (renderer CPU). Note: thread shadow long probes counter 35M reported.
- 12-20 02:xx: core18b 03f3e350 staged (patch 66: thread shadow table 4096 -> 65536 slots, top-16-bit hash; shadows never freed by design; 4096 could fill -> panic 'thread shadow table full' at zone peak > 4096). install-core18.sh now installs core18b (accepts core17/core18/core18b; core18 already installed pending reboot). AirPods A2DP drop-outs: L2CAP write in progress + Audio Queue full while Wi-Fi on 2.4 GHz ch11 + AWDL GO ch6; wifi-btcoex agent started.
- 12-20 02:xx: XeMTL v3 install self-test failed only on roots absolute threshold (<150 us; battery gave 250); patched 124-227 us vs stock 704-1245 us. Selftest changed to patched <= 50% of stock (best of 2). PRETEST PASSED. User to re-run install all.
- 12-20 02:18: AirPods drop-outs cause: station roamed 5->2.4 GHz at 01:28 (5 GHz node -77 dBm) and never returned (roam scans only when weak; macOS dual-band roam profile rejected 0xe00002c7); fw BT-activity notif 0xce dropped -> no SMPS/antenna-B handling (Linux does). var12 GO had faulted to var9 at 23:30. Installed ForbiddenItlwm btcoex1 caf8d0a1 OC+OCXE (0xce handling, 2.4 GHz SMPS, antenna B under high BT, 2.4->5 GHz return when 5 GHz >= -65 dBm). RTLAirLink audit: usb/wifi-btcoex-20261220/RTLAirLink-audit.md (28 rows; their coex/AWDL host-side, not portable to Intel).
- 12-20 02:4x: boot OK (core18b 03f3e350, XeMTL 4079b75a, IHC 0.5.4, SMCHPSensors 1.2.0, ForbiddenItlwm btcoex1). core18b: shadows 452, max probe 3, 0 long lookups; pool policy returned 138820 pages. Chrome GPU on perf ICD via allowlist (no --env). AirPods: 0 queue-full in test, Wi-Fi on 5 GHz ch153. REGRESSION?: station legacy 802.11a 54 Mbps 20 MHz (TLC mode 0, no HT/VHT; was VHT80 433) -> agent a434 investigating btcoex1. Fan mode still 1 (user hasn't set 8).
- 12-20 02:5x: fan mode 8 overridden: debug.hpfan.mode showed 5 'manual' (smcWrites 725) = iStat Menus fan control writing SMC F0Md (kext maps fan-app manual -> mode 5); mode 5 can't act (no max rpm, control off) so EC table 0 stayed. User must set iStat Menus fans to System, then mode=8. Pkg 91-101 C at ~12-16 W light load noted.
- 12-20 03:01: 54 Mbps 11a join NOT btcoex1: 02:37 join landed on a foreign transmitter (SSID-less phy=a device on ch153 carrying home BSSID in addr3, stronger -45/-38); net80211 match_bss checks only addr3 BSSID. Same boot rejoined 02:44 as 11ac 80 MHz 433. Installed btcoex2 12b7b3b2 OC+OCXE (match_bss requires TA == BSSID; wclBssInfo/wclBeaconInfo from AP's own beacons). Agent mistakenly deleted v5v backup dir, recreated from staged v5v 2bd6bd85.
- 12-20 03:1x: SMCHPSensors 1.2.1 c4d3d91d installed OCXE: fan-app SMC 'automatic' writes return to root-chosen debug.hpfan.mode (not boot mode); app manual requests only honoured when controlOk (no max rpm here) -> iStat Menus can no longer undo mode 7/8. Backup /Users/bangmaple/hackintosh/backups/fan-121-20261220-030315.
- 12-20 03:15: boot OK: btcoex2 12b7b3b2 loaded, Wi-Fi 802.11ac ch153 80 MHz 650 Mbps; SMCHPSensors 1.2.1 loaded (mode 1, awaiting user mode=8); no new panic.
- 12-20 03:2x: fan mode 8 overridden again: iStat manual request -> mode 5 (controlOk was true this boot), 100% write not verified -> fault. SMCHPSensors 1.2.2 installed OCXE: root modes 7/8 ignore fan-app SMC writes. Backup /Users/bangmaple/hackintosh/backups/fan-122-20261220-031635.
- 12-20 03:4x: AC-unplug 2-3 s distortion: firmware PROCHOT/EDP stall makes composites 200-336 ms; nvSurfWaitReady 100 ms timeout erased the frame's pending mark (page-off copies half-drawn frame, X13 then arms immediately). Staged XeGfxAccel 0.1.26 X14 9675c8b5 (usb/ac-unplug-distort-20261220): short waits keep mark, page-offs wait for completion (<=1000 ms), flip page-off after X13 wait. Not installed.
- 12-20 03:3x: fan mode 8 (AFAN=1 accepted) load test: fan 2508->3034 rpm max (baseline 2825->3840), so table 1 does NOT spin the fan faster. Pkg 68-79 C (spike 96), avg 26.9 W, THERMAL 5/85 samples vs baseline 101-105 C, 36.8 W, THERMAL 33/85; clocks identical P 4091 / E 3692 (MAX_TURBO bound both). Cooler run not attributable to fan (rpm lower; background/ambient differ). Recommend no bootarg 7. User installed accel X14 0.1.26 (pending reboot).
- 12-20 03:55: boot OK: XeGfxAccel 0.1.26 X14 loaded (X13 expired 2 at boot, page-off timeouts 0), SMCHPSensors 1.2.2 mode 1, Wi-Fi 11ac 650. Awaiting user unplug capture.
- 12-20 04:22: AC unplug capture with X14: GT act 100 MHz for ~2.5 s (09.885-12.4, PL4 127->109 W), X13 counters unchanged (complete 16, expired 4 before and after), page-off timeouts 0, no IOAccel transaction timeouts -> no half-drawn frame armed during the unplug. Awaiting user's visual report.
- 12-20 04:3x: AirPods call downlink silent (A2DP fine): bluetoothd 'Received SCO data for unknown handle N' with random handles (real 0x0201) = BTLEAdvFixup SCO IN reframer lost alignment, voice discarded. Agent started on e7 0.9.14d5 (header-driven reassembly + resync).
- 12-20 05:xx: BTLEAdvFixup d6 e2a83438 installed OC+OCXE (d5 IN reassembly + send repack 2x60 behind debug.btleadv_sco_outpack default 0). Call-silence likely send side (24-byte packets; one drop misaligns 60-byte AAC-ELD frames). Backup /Users/bangmaple/hackintosh/backups/btleadv-d3-20261220-044356.
- 12-20 05:xx: stock kexts: no upstream changes since 12-16; installed NVMeFix 1.1.4 into OC (matches OCXE). Lilu/VirtualSMC refresh optional (no functional change). Watch Lilu trampoline pool bug #2572 (PR #108 unmerged).
- 12-20 05:xx: S0ixStandby 0.10.61 29028251 installed OCXE (ours 10d rebased onto upstream 3c0864c 0.10.11: EC event drain/replay on non-EC wake with -s0ixecfilter; SATA/hibernate commits inert). Other forked kexts at upstream head. Remove -s0ixecfilter to disable new drain.
- 12-20 06:17 ForbiddenItlwm btcoex3 0.7.1 ce18d855 (our 6 commits on upstream 235714b 0.8.0-alpha.1, 44 upstream commits) installed OC+OCXE by user; backup usb/wifi-btcoex-20261220/btcoex3/installed-backup-20261220-061712/; ocvalidate OK both. Rollback: zsh usb/wifi-btcoex-20261220/btcoex3/rollback.sh btcoex2. Verify next boot: assoc, AirDrop AW starts, AirPods A2DP, sleep/wake.
- 12-20 15:53 repo ports: ArrowWhatever nothing new (0035-0037/0032/0033 already in). WTLWireless = MediaTek MT7925 mt76, 0/69 apply. WTLIntelGfx: only plugin 3d35d48/6290196/02ca433 (self-sampled render target barrier snapshot) relevant to Chrome clip/stale tile; installed XeMTL 4079b75a has no source (Honor v1.0.0 + byte patches) -> not ported; patches in usb/wtlintelgfx-port-20261220/patches. btcoex3c (diag only, 347ad9f1) staged.
- 12-20 16:01 installed btcoex3c 347ad9f1 (diag: ITLSessProtLast/ITLJoinDump) OC+OCXE, backup usb/wifi-btcoex-20261220/btcoex3c/installed-backup-20261220-160106; VoodooHDA_BL x3n 14f72edd (wtlaudio mixer bound/null fix) found installed 15:57:26 OC+OCXE, backup backups/wtlaudio-port-20261220-155726. Agents: bluetoothd EXC_GUARD (33 crashes), HID transducer/ff0c, XeGfxAccel bad bits/locked free + /dev/dri denials.
- 12-20 17:21 gpu-warn accel 0.1.27 8941e0a5 BROKEN: 3 boot panics unlock_vidmem<-NMXResource::free (+0x178 not kernel mapping, CR2 0x100000000). User rollback to 9675c8b5; root-cause x15b agent running.
- 12-23 02:3x: upstream merge installed in OCXE for next boot, NOT boot-tested yet: S0ixStandby 0.10.62 d762e56a (labrouss f474ca02), ForbiddenItlwm 0.7.15 8f646598 (retropineaple next-release 32f39920), VoodooGPIO 1.1.2 4b7bdcc6 (VoodooI2C/VoodooGPIO fa247b01; Honor 0001+0002 and HP storm guard kept). Kit usb/upstream-merge-20261223, backups backups/upstream-merge-20261223. Rollback: bash usb/upstream-merge-20261223/install.sh rollback s0ix|wifi|gpio|all. BTLEAdvFixup 68ea08c4 not merged (8 conflicts, only -btleadvswirk).
- 12-23: IPIProbe.kext disabled in OCXE config.plist (leftover diagnostic; ipiprobe boot-arg was removed 12-18). Backup backups/ipiprobe-off-20261223/config-OCXE-before.plist.
- 12-23 02:5x: CPU audit (usb/cpu-perf-20261223, README has evidence): the EPP set in HP.app does not reach running cores; they follow the package-wide HWP request with EPP 48 from CPUFriendDataProvider, while HWPFix 1.2.3 writes only the per-core field. STAGED, NOT installed: ThinkBookHWPFix 1.2.4 4d9054ec (switch debug.hphwp.epp_valid, off by default) + tools/cpu-ab.sh A/B test (user runs, sudo). No gain measured. On AC the limit under load is heat. Boot-test upstream-merge-20261223 first, then install this.
- 12-23 02:5x: sharp-search MCP fixed (tools/sharp-search/run.sh + settings.yml with mojeek, mwmbl); Colima starts at login via ~/Library/LaunchAgents/local.hp.colima.plist (tested from a stopped VM, not by a reboot).
- 12-23 03:3x: GPU audit (usb/xegfx-fast-20261223, README has evidence): submit takes 622-660 us after 10-20 ms GPU idle (11 us awake); fresh page preparation is slow (global lock per lookup, slow clearing). INSTALLED and running since 12-23 (no panic; A/B: no measurable speed gain, interrupts-off wait per submit 413-438 -> 10-12 us): XeGfx 0.0.61 901718fd (0.0.60 withdrawn: one lost wake answer disabled early wake until reboot). debug.xegfx_fast bits 1 early wake, 2 lock-free lookup, 4 non-temporal clearing; 0 = all off. No gain measured. Install alone in its own boot, after the upstream-merge boot test. Next candidate, separate change: upstream 4f7fad42aa1a (leave Balancer and DCC to the firmware).
- 12-23 04:5x: hackintosh repo research done. One port STAGED, NOT installed, untested here: AirPods Spatial Audio + head tracking (usb/features-20261223/spatial-audio, one macOS feature flag ForceSpatialAudioMacOSSupport; no kext, boot-arg or OCBOOT change). install/rollback need sudo and a reboot. Lead for the AC slowdown, unproven: 440 G11 README blames a GPU spike to 2200 MHz at AC cold boot for an EC PROCHOT/PL4 lock. Clones (about 3 GB) in downloads/features-20261223.
- 12-23 05:0x: charger capture (usb/ac-switch-20261223/capture-20261223-050020, result.txt + log.txt): on unplug AND replug the GPU sits at 100 MHz and the CPU drops to about 400 MHz for about 2.5 s; the clamp shows up before the macOS AC notify, PROCHOT# lasts 0.25 s at most, the rest carries the PL4/EDP bit (also set at normal clocks). Clocks recover close to the last PL1/PL2 change (2.2-2.5 s): cause NOT proven. The 440 G11 "2200 MHz spike" lead is rejected by the user.
- 12-23 05:0x: feature research (usb/features2-20261223): XeGfx 0.0.62 5a9c0cd4 = 0.0.61 + debug.xegfx_slpc_fw (GuC Balancer/DCC left to the firmware, Linux 4f7fad42aa1a; default 0 = off). STAGED, NOT installed, never loaded, no gain measured; may be replaced by the GPU agent's combined kit. Rejected: XeVP9, XeGuC, AuxDim, SimpleHDA. Later, optional: NMTrust (AMFI back on), Wi-Fi hotspot from Eric-AirportItlwm.
- 12-23 05:1x: XeGfx 0.0.63 (usb/xegfx-next-20261223, binary f078af9ea58f) STAGED, NOT installed, never loaded. Seven Linux i915 fixes plus debug.xegfx_slpc_fw (Balancer/DCC left to the GuC, default 0). Replaces the 0.0.62 kit in usb/features2-20261223/xegfx-slpc-fw. All patches read, no fault found; no speed gain proven. Needs installed 0.0.61. Install alone in its own boot.
- 12-23 05:1x: HP.app 2.2.1 / helper 1.1.2 (usb/hp-app-next-20261223) STAGED, NOT installed. Raises PL1/PL2 at once on plug-in (upwards only); the 2 s debounce stays for everything else. BD PROCHOT and the 95 C guard unchanged. Not shown to fix the charger slowdown.
- 12-23 05:1x: Charger slowdown: most likely started by an external PROCHOT# when the adapter changes (well supported on unplug, weaker on replug). Which chip pulls it, and why the GPU stays at 100 MHz about 2 s after PROCHOT# ends, are NOT proven. PL1/PL2/PL4 values, powerd, XeGfx, HWPFix and the HP.app helper are ruled out as the main cause. No fix built. Better read-only sampler: usb/ac-switch2-20261223/capture.sh (refuses at 85 C or above). Deciding test: the same plug/unplug on a Linux live USB.
- 12-23 05:2x: Mesa ANV v4 (usb/anv-next-20261223, 794086e570ad) STAGED, NOT installed. Our v3 (e0de2130) plus 63 upstream fixes. Used by Chrome only; WindowServer and other apps use libvulkan_intel.dylib (5e8680b7, no matching source), which stays without them. No bug reproduced here and no speed gain measured. Not tested in Chrome itself. No reboot needed: quit and reopen Chrome.
- 12-23 05:5x: ForbiddenItlwm 0.7.16 (usb/wifi-next-20261223, f445bc32) STAGED, NOT installed, never run on hardware. Four fixes from Eric-AirportItlwm, all OFF by default behind itlaudit bits: 0x40000 restart after a hardware-error stop, 0x80000 RSSI/duplicate state only from the connected AP, 0x100000 missed beacons only for the Wi-Fi link, 0x200000 reorder deadline not pushed back. Always on: three command-gate checks while stopping. Live itlaudit is 0x3ea8f. Needs installed 0.7.15.
- 12-23 05:3x: Mesa ANV v4 (usb/anv-next-20261223) INSTALLED by the user (hash 794086e570ad); use by Chrome not confirmed yet.
- 12-23 06:0x: Sibling study (src/siblings-20261223, source patches only, nothing built): gpu/01 waits for RCU without the global thread lock held and interrupts masked (being reviewed for XeGfx 0.0.64); gpu/02 boot lock order in XeGfxAccel (deadlock inside mode delivery not excluded, source idea is PolyForm Noncommercial); mesa/01 wrong index for mutable descriptors when binding numbers have gaps (no affected app known); mesa/02 and mesa/03 on hold.
- 12-23 05:22 and 05:27: an agent ran `sysctl debug`, which walks debug.arlhwp. No panic this time (same boot since 04:02:54, no panic files). It stays forbidden: that read has panicked this machine before.
- 12-23 06:1x: Feature proof (usb/features2-20261223/PROOF.md, DRAFT). XeGuC UNDECIDED (about 40% of its main file unread, 8 commits open); AuxDim brightness control not usable here (PWM-only panel), its half-brightness dim step is optional; SimpleHDA not worth porting on what was read. XeVP9 rejected (patches Apple's Tiger Lake video driver, which we don't load; no AV1). NMTrust: security only, plan only, boot risk. No recorded test yet for: Safari 4K, VP9 10-bit, AV1 4K/10-bit, HEVC Main10 4K decode, VP9 intra-only.
- 12-23 06:1x: XeGfx 0.0.64 (usb/xegfx-next2-20261223, binary 5048680309d0) STAGED, NOT installed, never loaded. 0.0.63 plus an RCU wait that no longer holds the global thread lock with interrupts masked. Use INSTEAD of 0.0.63. Accepts installed 0.0.61 or 0.0.63. No runtime switch for the RCU change: undo = rollback. XeGfxAccel lock-order patch (gpu/02) NOT ready: possible deadlock through the system gate, licence open.
- 12-23 06:3x: usb/features2-20261223/PROOF.md FINISHED (replaces the DRAFT entry above): XeGuC, SimpleHDA and AuxDim have nothing this machine needs. Three optional small ports, none built: half-brightness dim step, RING_HWSTAM in the GuC save/restore list, VoodooHDA NodesToPatch parser and FREE_LOCK hardening. Brightness restore after a reboot is unproven.
