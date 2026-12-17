# oc-portable-20261215: survive a macOS reinstall with as little as possible inside macOS

Staged only. Nothing here has been installed, and OCBOOT and the live config.plist were not touched. Everything that changes the machine is a script **you** run.

## TL;DR

| Piece | Where it ends up |
|---|---|
| All other kexts (38 enabled Kernel->Add entries), ACPI, DeviceProperties, boot-args, csr, XeGfx NVRAM gates (incl. `xegfx-disp-kms=3`) | **Already in OpenCore.** They survive any reinstall, and there is nothing to change. |
| XeGfx core + XeNative | **Can move to OpenCore** (Boot KC deps only, firmware linked in). Staged as an OCXE trial: `efi-stage/install-efi.sh xe-core`. |
| XeGfxDisplay, XeGfxIntelFB, XeGfxAGDC, XeGfxAccel | **Cannot move.** They link against families that exist only in the System KC. They must sit in /Library/Extensions + the Aux KC. |
| Metal/Vulkan/VT userland, DMIC daemon + HAL plug-in, launchd jobs, tools, HiDPI override, pmset/update prefs | **Cannot move.** OpenCore cannot write APFS. One idempotent `sudo bash post-install.sh` restores all of it from a 161 MB payload snapshot. It also installs a boot-time self-heal job for the Aux KC. |
| Package route | `pkg/HP-OC-Portable.pkg` with a first-boot job. It can make an erase-install truly hands-off **if** `startosinstall --installpackage` accepts it, which it probably does only when the pkg is Developer-ID signed (see §3). |

## 1. What is proven, and what is speculative

**Proven on this machine** (commands in INVENTORY.md):
- **Where the families live.**
  - IOGraphicsFamily, IONDRVSupport, IOAcceleratorFamily2 and AppleGraphicsDeviceControl are only in `SystemKernelExtensions.kc`.
  - The Boot KC contains only IOSurface.
  - None of those kexts has an executable in /S/L/E, so `Kernel->Force` has nothing to load.
- **The four kexts link against those families.** The XeGfx core and XeNative do not; they link only against Boot KC kexts.
- **The XeGfx core does not need its Resources folder.**
  - The installed core (19ce511a) carries GuC/HuC/GSC inside the executable (byte-for-byte match at offsets 3480368, 3800704 and 4361872).
  - `xg_fw_load` (src/NvGfx-combined `gpu/xegfx/shim/src/xnu/xg_misc.cpp`) serves the embedded table before `OSKextRequestResource`.
- **The "restricted lookup table" message is harmless.**
  - `kernelmanagerd: error: tried to insert an invalid codeful kernel extension in the restricted lookup table` is logged at every boot.
  - It appears for all eight /Library/Extensions kexts, including Apple's own HighPoint and AppleMobileDevice.
  - All six XeGfx kexts load anyway. It is noise, not a reason to avoid either OC or the Aux KC.
- **The kit's dry runs work.** `post-install.sh --status` / `--dry-run` / `--dry-run --oc-core` / `--dry-run --uninstall --all` ran against the live system without root.
- **The three EFI modes produce valid configs.**
  - `apply_oc_portable.py xe-core`, `xe-core-off` and `gop` were each applied to temp copies of the live OC/OCXE configs: ocvalidate 1.0.8 "No issues found" on all three.
  - `xe-core-off` restores the original byte-identical (PlatformInfo excluded from the comparison, and the temp copies were deleted).
- **The payload and package build.** The payload built from the live system (56 files, checksums in `payload/payload.sha256`), and the pkg builds (unsigned).

**From documentation and other projects (not tested here):**
- **OpenCore's scope.** OC edits only the `kernelcache`/`prelinkedkernel` file and resolves dependencies inside it:
  - [Configuration.tex](https://github.com/acidanthera/OpenCorePkg/blob/master/Docs/Configuration.tex) ("Load kernel extensions (kexts) from the system volume if they are not cached…", "Remove selected kernel extensions (kexts) from the prelinked kernel")
  - [OpenCoreKernel.c](https://github.com/acidanthera/OpenCorePkg/blob/master/Library/OcMainLib/OpenCoreKernel.c)
  - [PrelinkedKext.c](https://github.com/acidanthera/OpenCorePkg/blob/master/Library/OcAppleKernelLib/PrelinkedKext.c) ("OCAK: Dependency %a was not found")
- **Same failure pattern for VoodooHDA on 11.3+.** The maintainer's answer was "Use /Library/Extensions": [acidanthera/bugtracker#1658](https://github.com/acidanthera/bugtracker/issues/1658), and on Force: [#1730](https://github.com/acidanthera/bugtracker/issues/1730). Dortania's Tahoe page does the same for VoodooHDA: [Dortania Tahoe](https://dortania.github.io/OpenCore-Install-Guide/extras/tahoe.html).
- **KC linking rules.** From `man kmutil` on 26.7:
  - The Boot KC holds the kexts needed to bootstrap.
  - The System KC is "prelinked against the boot kext collection".
  - The Aux KC is "prelinked against the boot kext collection and, if present, the system kext collection", built by kernelmanagerd, and loads after a reboot.
  - Apple: [Platform Security, kexts](https://support.apple.com/guide/security/sec8e454101b) and [Installing a custom kernel extension](https://developer.apple.com/documentation/apple-silicon/installing-a-custom-kernel-extension). Background: [Eclectic Light](https://eclecticlight.co/2024/12/03/managing-kernel-extensions/).
- **Precedent for an OC-injected XeGfx core.** samwu07's MTL ThinkBook injects the XeGfx core with OC on Sequoia, because "the GuC firmware is embedded in the binary, so no on-disk bundle is needed" (`src/xegfx-thinkbook14plus-mtl/opencore/build_clean07.py:8-11`). WTLIntelGfx README:98 says `OSKextRequestResource` failed for their Aux KC kext, which is why they link the firmware in.
- **Reinstall keeps the Data volume.** "Reinstalling macOS doesn't remove your apps or personal data" ([Apple 102655](https://support.apple.com/en-us/102655)). /Library, /usr/local, /var/db and NVRAM survive an in-place reinstall; an erase-install keeps nothing on APFS.
- **Minor OTAs rebuild the Aux KC from /Library/StagedExtensions.** This is one user's report on 15.7.x ([Apple forums 804821](https://developer.apple.com/forums/thread/804821)), unconfirmed by Apple. `org.hp.oc-portable.selfheal` covers the case where it doesn't happen.
- **`startosinstall --installpackage` wants a signed distribution package.** This comes from MacAdmins reports, not Apple docs ([Jamf thread](https://community.jamf.com/t5/jamf-pro/erase-and-instal-install-package/m-p/196855)).

**Speculative, to be settled by the test plan:**
- Whether an OC-injected XeGfx core behaves identically to the Aux KC copy (load timing, sysctls, GT1 path).
- What happens while both copies exist during trial phase 1: same bundle ID in the Boot KC and the Aux KC. The expectation, from OSKext semantics, is that the Boot KC copy loads first and the Aux copy is skipped as "already loaded". It is untested.
- Whether an unsigned `HP-OC-Portable.pkg` is accepted by `startosinstall --installpackage`.

## 2. Files

```
post-install.sh              the one macOS-side script (20 KB). Keep a copy on OCBOOT.
lib/manifest.txt             the 34 items it manages (shared with build-payload.sh)
payload/payload.tar.gz       113 MB snapshot of the installed, known-good userland + 6 XeGfx kexts
payload/payload.sha256       per-file sha256 (post-install verifies before installing anything)
payload/spvcache.tar.gz      48 MB warm Liquid-Glass shader cache (optional)
payload/MANIFEST.txt         build info + kext versions/hashes
tools/build-payload.sh       re-snapshot after every validated change (no sudo)
tools/build-pkg.sh           build pkg/HP-OC-Portable.pkg (optionally --sign "Developer ID Installer: …")
tools/pkg-scripts/postinstall
pkg/HP-OC-Portable.pkg       unsigned, 142 MB (sha256 in .sha256)
efi-stage/Kexts/{XeGfx,XeNative}.kext   copies of the installed Aux KC kexts (core 19ce511a, XeNative e0d5c2c8)
efi-stage/apply_oc_portable.py          config editor (copy-in/copy-out, never in place, never touches PlatformInfo)
efi-stage/install-efi.sh                applies a mode to ONE profile (default OCXE), with backup + ocvalidate
efi-stage/config-snippet-xe-core.plist  the two Kernel->Add entries, for reference
INVENTORY.md                 every macOS-side component, who installs it, can it move, how
```

Payload snapshot: 03:16:57. The XeGfx core in it is **19ce511a**, the last booted core. A newer core, **743c6aac** (core-gt1fix2 base), was put into /Library/Extensions at 03:16 and the Aux KC was rebuilt at 03:20 by another session; it has not been booted yet. Once it is proven, run `bash tools/build-payload.sh` (and `bash tools/build-pkg.sh`). Until then `post-install.sh` would put 19ce511a back. Use `--only-missing` on a running system to avoid that.

## 3. Where things must live so a reinstall can't take them

- **OCBOOT** has only 33 MB free; the payload is 161 MB. Put the small kit there:
  `mkdir -p /Volumes/OCBOOT/oc-portable && cp -R post-install.sh lib efi-stage /Volumes/OCBOOT/oc-portable/` (about 8 MB with efi-stage).
- **The payload** goes on the exFAT `image` partition (disk0s3, 20 GB free), which no macOS install erases. The tarball keeps the Unix modes that exFAT can't:
  `mkdir -p /Volumes/image/oc-portable-20261215 && cp -R payload pkg /Volumes/image/oc-portable-20261215/`.
  `post-install.sh` finds it there automatically. A second copy on a USB stick, or on the Windows partition (macOS reads NTFS), protects against losing disk0s3.
- No secrets in either place. The payload has no serial/MLB/UUID/ROM/MAC and no fingerprint data. dmic-blob.bin is the NHLT microphone blob, not a key. Check with `tar -tzf payload/payload.tar.gz`.

## 4. Exact steps after a reinstall

### A. In-place "Reinstall macOS" (Data volume kept)
1. Run the installer and its reboots from **"OpenCore GOP"**: F9 → Boot from EFI file → `EFI/OCGOP/OpenCore.efi`. It boots with UEFIGraphicsFB and the XeGfx gate closed, so it always gets a desktop.
2. Afterwards boot the default "OpenCore (HP macOS)".
   - If the desktop comes up, the Aux KC survived. Nothing more to do.
   - If it hangs at the display hand-off, the Aux KC was dropped. `org.hp.oc-portable.selfheal` has already rebuilt it during that boot (≈30 s after launchd starts), so hold power, boot again, done.
   - Without selfheal, boot OCGOP and run `sudo bash /Volumes/OCBOOT/oc-portable/post-install.sh`, then reboot.

### B. Erase-install (Data volume new)
1. Boot OCGOP → Recovery → erase → install (HP-NOTES "Install procedure").
   - Optional zero-touch: add `--installpackage /Volumes/image/oc-portable-20261215/pkg/HP-OC-Portable.pkg` to the `startosinstall` line. If it is refused because it is unsigned, continue without it.
   - If it is accepted: the first boot runs everything, restarts once, and the next boot is accelerated. Nothing to do inside macOS.
2. Finish Setup Assistant on OCGOP (GOP desktop).
3. Run **one** command, then reboot to the default entry:
   `sudo bash /Volumes/OCBOOT/oc-portable/post-install.sh`
   Or double-click `HP-OC-Portable.pkg`. On a running system its postinstall runs the same script without an automatic restart.
4. Manual leftovers, which can't be automated:
   - Allow `xebrightkeys` in System Settings → Privacy → Accessibility.
   - Re-run `usb/ridgekey-1.1.2/install.sh` and enrol a finger, if wanted.
   - Pick "Internal Microphone (DMIC)" in Sound.
   - Opt-in NVRAM gates (`xegfx-media-gt`, `xegfx-vt-oop`), only if you were using them.

`post-install.sh` options: `--dry-run`, `--status`, `--only-missing`, `--uninstall [--all]`, `--oc-core`, `--no-pmset`, `--no-auxkc`, `--no-spvcache`, `--no-selfheal`, `--force-build`, `--payload DIR`.
- It refuses a build other than 25G342 without `--force-build`.
- It verifies every payload file's sha256 before writing.
- It backs up everything it replaces to `/var/db/hp-oc-portable/backup-<ts>/`, with an undo list in `installed.txt`.
- It rebuilds **only** the Aux KC, with the same `kmutil create -n aux … -z` as install-video-system.sh. It checks that the new KC holds every expected bundle ID before swapping it in.
- It never writes NVRAM or OCBOOT, and never touches `debug.arlhwp`.
- Log: `/var/log/hp-oc-portable.log`.

## 5. Test plan: XeGfx core + XeNative from OpenCore (trial on OCXE, default OC untouched)

Risk: if the Boot KC copy misbehaves, the boot can hang at the XeGfx bring-up. Every step below leaves "OpenCore (HP macOS)" (EFI/OC) exactly as it is, so a power-cycle into that entry is always the way back.

0. Preconditions:
   - Boot the default entry normally and `bash post-install.sh --status` shows 0 problems.
   - Note the core sha: `shasum -a 256 /Library/Extensions/XeGfx.kext/Contents/MacOS/XeGfx`.
   - If the live core is no longer 19ce511a (it is 743c6aac since 03:16), copy that exact kext into `efi-stage/Kexts/` first: `rm -rf efi-stage/Kexts/XeGfx.kext && cp -R /Library/Extensions/XeGfx.kext efi-stage/Kexts/`. The EFI copy and the Aux copy should be the same build during the trial.
1. `bash efi-stage/install-efi.sh xe-core --dry-run`, then `bash efi-stage/install-efi.sh xe-core`. It:
   - adds 8.2 MB to EFI/OCXE/Kexts (33 MB free);
   - backs up the config to `~/hackintosh/backups/config-OCXE-pre-ocportable-xe-core-<ts>.plist`;
   - runs ocvalidate.
2. Reboot. In the picker choose **"OpenCore XeGfx (HP)"** (EFI/OCXE) once. The Aux KC copies are still there.
3. Check:
   - `bash post-install.sh --status`: XeGfx and XeNative should show "(Boot KC / OpenCore)", the other four "(Aux KC)".
   - `sysctl debug.xegfx_stage` should be 7.
   - Metal works (`system_profiler SPDisplaysDataType`, gpubench), brightness keys work, sleep/wake works once.
   - `/usr/bin/log show --last boot --predicate 'process == "kernelmanagerd"' | grep -i -E "XeGfx|XeNative"` should show only the known "restricted lookup table" lines and no duplicate/link errors.
   - No panic in /Library/Logs/DiagnosticReports.
4. If it fails (hang, black screen, panic): hold power → boot "OpenCore (HP macOS)", which is unchanged → `bash efi-stage/install-efi.sh xe-core-off` (OCXE entries removed; config backup in ~/hackintosh/backups).
5. If it passes, phase 2 makes it permanent. Both of these together, then reboot the default entry:
   - `bash efi-stage/install-efi.sh xe-core --profile OC`
   - `sudo bash post-install.sh --oc-core`: removes XeGfx/XeNative from /Library/Extensions (backed up) and rebuilds the Aux KC with the four remaining kexts.

   After phase 2, a core update means copying the new kext into `EFI/OC/Kexts` and `EFI/OCXE/Kexts`, with no Aux KC rebuild. Keep `efi-stage/Kexts` in sync too.
6. Phase-2 rollback:
   - If the desktop works: `sudo bash post-install.sh --uninstall` restores the two kexts and rebuilds the Aux KC; then run `bash efi-stage/install-efi.sh xe-core-off --profile OC` and the same for `--profile OCXE`.
   - If it doesn't boot: boot **OCSAFE** (`-x` skips the Aux KC, GOP desktop) or OCGOP, run the same commands, and reboot.

What it buys: after an erase-install, two of the six kexts (the ones that change most often, the core above all) already come from the EFI. It does **not** remove the need for `post-install.sh`, because the four IOGraphics kexts and the userland still need the Data volume.

## 6. Optional: refresh the GOP/installer profile

EFI/OCGOP is the 2026-12-14 18:4x GOP profile, with older kexts. It is fine for installing. To give it today's kexts and ACPI:

`bash efi-stage/install-efi.sh gop --profile OCGOP --sync-from OC`

It needs 42 MB for a side-by-side copy. Either free space first (the old `/Volumes/OCBOOT/opencore-*.txt` logs are about 22 MB), or use `INPLACE=1`, which removes OCGOP after a .tgz backup. OC and OCXE can't be targeted.

## 7. Options evaluated and rejected

- **Inject the four IOGraphics kexts with OC.** Impossible. Their dependencies are System KC only. Force has no executables to load, and Block can't remove System KC kexts.
- **Rebuild Boot/System KCs with a KDK, OCLP-style.** Forbidden here (BootKC rule). The Honor port also hit "System KC UUID … linked against" panics doing it (repo_src PORTING-PLAN:25).
- **OC writes files into macOS.** It can't. OC has no APFS write path, and Lilu's user patcher only patches code in memory.
- **A "dropper" kext injected by OC that writes plists/scripts to the Data volume after mount** (Lilu `FileIO::writeBufferToFile` exists). Technically possible, but it would be a custom kernel-side installer that writes into launchd's paths at boot. Not built: high risk, and the package route plus selfheal cover the same need.
- **Seeding the new Data volume from Recovery right after `startosinstall`.** The installer recreates or finishes the Data volume across its reboots, so it is not robust. The pkg route is the supported equivalent.

## 8. Rollback summary

| What | Undo |
|---|---|
| EFI trial (OCXE) | `bash efi-stage/install-efi.sh xe-core-off` (or restore `~/hackintosh/backups/config-OCXE-pre-ocportable-*.plist`) |
| EFI phase 2 (OC) | `bash efi-stage/install-efi.sh xe-core-off --profile OC` + `sudo bash post-install.sh --uninstall` |
| post-install run | `sudo bash post-install.sh --uninstall` (undo the last run from its backup) or `--uninstall --all` (remove the whole stack). Afterwards boot OCGOP, because the default entry expects XeGfx. |
| pkg | `sudo bash "/Library/Application Support/HPPortable/post-install.sh" --uninstall --all`, then `sudo rm -rf "/Library/Application Support/HPPortable"` and `sudo pkgutil --forget org.hp.oc-portable` |
| GOP refresh | restore `~/hackintosh/backups/EFI-OCGOP-pre-ocportable-gop-<ts>.tgz` into /Volumes/OCBOOT/EFI |
