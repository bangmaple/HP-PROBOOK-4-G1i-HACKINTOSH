# DRM / FairPlay on the HP ProBook 4 G1i (Tahoe 26.7.3), 2026-12-15

Status: research done, one optional low-risk trial staged (HPUnfair, Apple Music lossless/radio only). Nothing installed.
Chrome/Firefox (Widevine, a software CDM) keep working and stay the answer for video streaming.

## 1. Verdict per service

| Service | DRM it uses on an Intel Mac | Needs | This machine | Verdict |
|---|---|---|---|---|
| Netflix in Safari | FairPlay Streaming (FPS 2.x/3.x, CoreLSKD) | AppleGVA hardware decoder with key exchange (`ke1`) + HDCP | no AppleGVA decoder, no HDCP service | **Impossible. Use Chrome/Firefox.** |
| Disney+ / Apple TV+ in Safari (tv.apple.com) | FPS (FairPlay 4.x for TV+) | same | same | **Impossible. Use Chrome/Firefox for Disney+.** |
| Apple TV app: purchased/rented films, TV+ episodes | FairPlay 4.x (CoreLSKD) | same, plus a T2 for 4K | same | **Impossible** |
| Apple TV app: trailers, previews | usually unencrypted HLS | any decoder | XeMTL VT decoder / software | Expected to work (test T1) |
| Apple Music, normal AAC, downloads | FairPlay 1.x audio (CoreFP, software) | CPU only | ok | Expected to work (test M1) |
| Apple Music lossless / Hi-Res / radio | FPS/HLS audio (CoreLSKD), software decode | CPU only, but CoreLSKD checks the CPU | raw CPUID = Arrow Lake 0xC0652, a CPU Apple never shipped | **Unknown. Test first; if it fails, the HPUnfair trial (section 5) is the one thing worth trying** |

Proven = backed by local evidence (evidence/system-facts-20261215.txt) or upstream source. Speculative = marked as such.

## 2. Root cause (proven)

On an Intel Mac, protected video always goes through **AppleGVA**. AppleGVA either hands the encrypted samples and the
FairPlay key (the `ke1` key exchange) to a GPU decoder plugin, or it refuses. macOS 11+ removed the software FairPlay
video decoders entirely (WhateverGreen FAQ.Chart "DRM on macOS 11+", URL below).

1. **AppleGVA has no decoder plugin for this GPU (proven, local).** AppleGVA's plugin table in the Tahoe 25G342 shared
   cache (dyld_shared_cache_x86_64h.02 @0xc64c946) lists only `NVIDIA VP4`, `INTEL IVB/HSW/BDW/SKL/KBL/ICL` (online and
   offline) and `ATI`. It selects one from the `IOVARendererID` property of the IOAccelerator. If that is missing, it fails
   with "LoadAllGPUAccelerators, IOVARendererID property not found". The Arc 140T accelerator here is XeGfx's
   `NMXAccel` (MetalPluginName `../../../Library/GPUBundles/XeMTLDriver`). It has **no `IOVARendererID` and no `IOGVA*`
   keys** (ioreg). The HW H.264/HEVC decode that works now comes from XeMTLDriver registering its own VideoToolbox
   decoders. That is a third-party VT decoder path, and FairPlay content never reaches it.
2. **Faking `IOVARendererID` cannot help.** The Intel VA plugins (AppleIntelKBL/ICLGraphicsVADriver.bundle) talk to Apple's
   AppleIntel*Graphics kernel user clients and to PAVP, which is set up with the Intel ME. Apple Macs ship an Apple-provisioned
   ME. A PC ME lacks Apple's certificate, so even on real Haswell..Ice Lake iGPUs with Apple's own driver "DRM is broken for
   iGPU-only systems" (Dortania). Arrow Lake has no Apple driver at all. No Intel ME client driver is attached here either
   (AppleIntelMEIDriver/MEClientController: 0 instances).
3. **No HDCP provider exists (proven, local).** IOHDCPFamily is present. Its providers are AppleSEPHDCPManager
   (matches `sep-endpoint,hdcp`, i.e. the SEP inside a **T2**) and AppleKMPHDCPManager (`kmp-endpoint,hdcp`), but there
   are 0 instances of AppleSEPManager, AppleSEPHDCPManager, AppleKMPHDCPManager and IOHDCPInterface. The XeGfx framebuffer
   publishes no HDCP attributes. FairPlay 2.x/3.x/4.x and FP 1.x HD movies all require HDCP (WEG chart: SW2/HW2/HW3/HW4).
4. **The only hackintosh route to FairPlay video is a supported AMD dGPU** (Polaris+ on an iGPU-free or iMacPro1,1/MacPro7,1
   setup, using `AMDRadeonVADriver`). WEG says "Only iGPU-free Macs can get full DRM access, and only with a compatible AMD
   GPU." This laptop has an iGPU only, so there is nothing to switch to.

### What the WhateverGreen knobs do, and why none of them apply here
- `shikigva=*` (16/80/128/256...): the Shiki module, which WEG runs **only below Big Sur** (kern_weg.cpp: `unfair` runs on
  `>= BigSur`, `shiki`/`cdf` otherwise). It is dead on Tahoe. "Shiki functionality is not planned for macOS 11+."
- `-wegtree` / `wegtree=1` / `rebuild-device-tree`: forces WEG's **device renaming** (GFX0->IGPU etc.) on Apple firmware.
  It has nothing to do with DRM.
- "ForceOnlineRenderer": AppleGVA's per-board-id `forceOfflineRenderer` key (Info.plist "System Support"). It picks between
  the Intel online and offline renderers. The MacBookPro16,2 entry is
  `{hwe, hweBGRA, ke1, pp=3, facetimeDecode, facetimeLPEnc, burstSize=4}`, with no forceOfflineRenderer. It only matters
  when an Intel plugin loads, which never happens here. (The SSV is sealed anyway.)
- `gvaForceAMDKE`, `gvaForceAMDAVCDecode`, ... (`defaults write com.apple.AppleGVA`): these force the **AMD** decoder. There is
  no AMD GPU. Domain `com.apple.AppleGVA` does not exist here, and nothing is set.
- `unfairgva` (Big Sur+), from WEG kern_unfair.cpp (commit 17a78749): it adds **no decoder**. It only relaxes policy:
  - bit 1: in CoreLSKD/CoreLSKDMSE, `mov eax,1; cpuid` -> `mov eax,0x306C3` (Haswell signature) for "old CPUID".
  - bit 2: in VideoToolbox (shared cache), the `"MacPro5,1\0MacPro6,1\0"` model list becomes this Mac's model
    ("relax HDCP requirements").
  - bit 4: AppleGVA reads `hwgva-id` (= iMacPro1,1 board `Mac-7BA5B2D9E42DDD94`) instead of `board-id`. This forces the AMD
    path. On Tahoe the same `board-id\0hw.model` string is also in **AppleVPA** (camera noise reduction model check), so
    bit 4 would also hit that. It is useless and risky here, so the staged script refuses 4/5/6/7.
  - All three patch targets still exist byte-for-byte on 25G342 (CoreLSKD: 4 sites, one per 4K page; VT list: 1;
    AppleGVA/AppleVPA board-id: 1+1). So unfairgva is **not "broken on Sonoma+" mechanically**. Field reports on
    Sonoma/Sequoia say Apple TV video still fails without AMD, while `unfairgva=7` brought back **Apple Music lossless and
    radio** on an iGPU hackintosh (anecdotal, mixed replies). That matches the analysis: it can help audio FPS, never video.

## 3. T2 / SMBIOS (documented, no change made)
- MacBookPro16,2 is a T2 Mac. On real T2 Macs, HDCP keys are handled by the T2 SEP (AppleSEPHDCPManager), and Netflix UHD
  explicitly requires "Apple processor or Apple T2 Security chip". The T2 SMBIOS is **not** what blocks DRM here. On other
  hackintoshes, iMacPro1,1 (also T2) plus an AMD dGPU gets full DRM. The blocker is the missing GPU decoder and HDCP path
  (section 2).
- **There is no non-T2 Tahoe SMBIOS.** Every Intel Mac Tahoe supports is a T2 Mac: MacBookPro16,1/16,2/16,4,
  iMac20,1/20,2, MacPro7,1. MacBookPro15,x (2018/2019) are T2 too, and Tahoe does not support them. iMac19,1 is non-T2 but
  also dropped by Tahoe.
- Switching to an unsupported non-T2 model (iMac19,1, MacBookPro14,x) would need `-no_compat_check`/RestrictEvents
  spoofing. It would lose OTA updates, give a new iMessage/FaceTime/iCloud identity (serial/MLB/ROM are tied to the model),
  and break the CPUFriendDataProvider/XCPM tuning (built for this board-id; HWPFix PL fix). It would **still not give a
  FairPlay decoder** (WEG chart row "iGPU, IM/MM": iTunes movies NO, TV+ NO, Prime/Netflix NO even on Catalina). **Not
  recommended. Stopped here.**

## 4. What I checked on this machine (read-only)
See `evidence/system-facts-20261215.txt`. In summary: Lilu 1.7.3 loaded. WhateverGreen 1.7.2 is in EFI/OC/Kexts but
`Enabled=False` (disabled 12-14 when UEFIGraphicsFB replaced it). No shikigva/unfairgva/wegtree boot-args. No IOGVA keys.
No HDCP/SEP/ME services. AppleGVA 113.56. Kernel CPUID is spoofed to Comet Lake (0xA0655 via OC Cpuid1Data), but **user
space executes raw CPUID = 0xC0652 (Arrow Lake)**; CoreLSKD reads it directly. Unified log: no FairPlay playback attempt in
the last 6 h. A 3-day scan shows only `adid` A4/A5 = -45053/-45052 at each boot (ADI/anisette provisioning, likely benign)
and AMPLibraryAgent storefront noise. HDCP is not reported anywhere.

## 5. Staged trial: HPUnfair.kext (optional, Apple Music lossless/radio only)

**Why not just enable WhateverGreen with unfairgva:** WEG would also rename the Arc IOPCIDevice GFX0->IGPU and HECI->IMEI on
non-Apple firmware. It would run igfx against an unknown Arrow Lake device-id and copy the boot console into the first
IOFramebuffer (needs `gfxrst=4` with XeGfx displays, per NvGfx TROUBLESHOOTING). XeGfxIntelFB/XeGfxFBClaim match
`IONameMatch "display"`. That is too much blast radius for an audio-only, speculative gain.

**HPUnfair 1.0.0** = WEG's `kern_unfair.cpp` logic only, as a separate Lilu plugin:
- no renames, no framebuffer hooks, no IOKit edits (bit 4 is the only one that sets a property, and it is refused by the config script);
- own boot-arg `hpunfair=<mask>` (cannot double-apply with WEG's `unfairgva`); absent/0 = loads, installs nothing, inert;
  `-hpunfairoff` = Lilu skips it; not started in safe mode;
- status without root: `sysctl debug.hpunfair.status` ->
  `version=1.0.0 mask=1 routed=1 model=MacBookPro16,2 hits_cpuid=N hits_hdcp=N hits_boardid=N`.
- Binary `build/HPUnfair.kext/Contents/MacOS/HPUnfair` sha256 `cc0c9faa7adbd54106b18ecfc96dd88c5ab9375abc3c35b08c1556e368ec697d`
  (UUID derived from content). **Reproducible:** built twice into different dirs, bundles byte-identical.
  Build: `bash src/build.sh` (defaults: MacKernelSDK `~/hackintosh/src/S0ixStandby/MacKernelSDK` @3f750085, Lilu 1.7.3
  source `~/hackintosh/src/S0ixStandby/Lilu/Lilu` @05001c39; plain clang from CLT, `-ffile-prefix-map`).
- Imports: every undefined symbol is either a Lilu 1.7.3 export or already imported by the loaded WEG/RestrictEvents/HWPFix
  (checked with `nm -u`). `kmutil libraries` resolves all kernel symbols to kpi.bsd/iokit/libkern 25.6.0.
- `_cs_validate_page` is also routed by RestrictEvents (revpatch). Lilu chains routes, the same as the common
  WEG+RestrictEvents setup on Big Sur+.
- Per-page simulation against the real 25G342 files: the CoreLSKD CPUID pattern hits 4 distinct pages (x86_64 slice,
  `48 C7 C0 01 00 00 00 0F A2` = `mov rax,1; cpuid` -> `mov rax,0x306C3; nop; nop`). None straddle a page boundary.
- Speculative: whether CoreLSKD's CPUID check is what blocks lossless here. **Only do this if test M2/M3 fails at baseline.**

Config edits were validated only on temp copies of /Volumes/OCBOOT/EFI/OC/config.plist (ocvalidate 1.0.8: "No issues
found" for each step; `remove` restores the byte-identical original). See `config-stage/*.diff` and
`ocvalidate-results.txt`. PlatformInfo is never touched or copied.

## 6. Test plan (do the baseline first; one capture per test)
Run each test with `zsh ~/hackintosh/usb/drm-20261215/tools/drm-capture.sh <label>` (read-only, no sudo). It saves
`hw-test-<time>-<label>/` with the DRM log window, errors and hpunfair status. Note the exact on-screen message or code.

Baseline (no changes, current boot):
- **M1** Music: play a normal (AAC) catalog song while signed in. Expected: plays.
- **M2** Music: Settings -> Playback -> Audio Quality -> Lossless (and Hi-Res). Play a song with the "Lossless" badge and
  check the badge shows while playing. Expected: unknown (this is the open question).
- **M3** Music: Radio tab -> Apple Music 1 live. Expected: unknown.
- **T1** TV app: play a trailer/preview of any film. Expected: plays (unencrypted).
- **T2** TV app: a free Apple TV+ episode (needs Apple Account). Expected: fails (FP4: black, spinner or "can't be played").
- **S1** Safari: tv.apple.com, same free episode. Expected: fails.
- **S2** Safari: Netflix (any title). Expected: fails with an `S7xxx`/`S7363-...` code. (`M7701-1003` is the Chrome/Widevine
  code; `S7701-1003` = Safari private browsing, so rule that out first: non-private window.)
- **S3** Safari: Disney+. Expected: fails. **C1** the same in Chrome: expected to play (Widevine software, lower resolution).

If M2 and M3 work at baseline: stop. Nothing to install, and this kit is documentation only.

## 7. Install (only if M2 or M3 fails). User runs these. One change per boot, OCXE first, don't combine with other trials.
0. Back up: `cp /Volumes/OCBOOT/EFI/OCXE/config.plist ~/hackintosh/backups/config-OCXE-pre-hpunfair-$(date +%Y%m%d-%H%M%S).plist`
   (and the same for OC before step 4).
1. **Boot A, kext inert:**
   ```
   cp -R ~/hackintosh/usb/drm-20261215/build/HPUnfair.kext /Volumes/OCBOOT/EFI/OCXE/Kexts/
   shasum -a 256 /Volumes/OCBOOT/EFI/OCXE/Kexts/HPUnfair.kext/Contents/MacOS/HPUnfair | cut -c1-8   # cc0c9faa
   python3 -I ~/hackintosh/usb/drm-20261215/tools/hpunfair-config.py /Volumes/OCBOOT/EFI/OCXE/config.plist add-kext
   ~/hackintosh/tools/oc/x/Utilities/ocvalidate/ocvalidate /Volumes/OCBOOT/EFI/OCXE/config.plist | tail -1
   ```
   Reboot into "OpenCore XeGfx (HP)" (OCXE). Verify: `sysctl debug.hpunfair.status` shows `mask=0 routed=0`, plus
   `zsh ~/hackintosh/tools/hp/postboot-check.sh` and `~/hackintosh/tools/vtcheck/vtcheck2` (HW=yes).
2. **Boot B, bit 1 (CPUID only):** `python3 -I .../hpunfair-config.py /Volumes/OCBOOT/EFI/OCXE/config.plist mask 1`, then
   ocvalidate and reboot to OCXE. Verify `mask=1 routed=1`. Open Music and play lossless: `hits_cpuid` should become > 0 once
   CoreLSKD is paged in. Repeat M2/M3 (and T2/S1 for the record) with drm-capture.
3. **Boot C, only if B didn't fix it: bits 1+2:** `... mask 3`, then reboot. Verify `hits_hdcp` > 0 after playing any video.
   Re-check `vtcheck2` HW=yes, because bit 2 touches VideoToolbox's decoder-selection model list. Repeat M2/M3.
4. If B or C fixes lossless: apply the same kext plus the same `mask N` to EFI/OC (keep OC and OCXE identical) and log it in
   HP-NOTES. If neither helps: roll back (below). The result proves CoreLSKD's CPU/HDCP policy is not the blocker.

## 8. Rollback
- Immediate: boot the other profile (OC is untouched until step 4), or OCSAFE (safe mode: Lilu doesn't start HPUnfair).
- Permanent: `python3 -I ~/hackintosh/usb/drm-20261215/tools/hpunfair-config.py <config.plist> remove` (this removes both the
  boot-arg and the Kernel->Add entry; verified to restore the byte-identical config), then
  `rm -rf /Volumes/OCBOOT/EFI/<P>/Kexts/HPUnfair.kext` and ocvalidate. Or restore the step-0 backup.

## 9. Sources
- WhateverGreen DRM chart and macOS 11+ notes (unfairgva bits, gvaForceAMD*, "software DRM decoders were removed"):
  https://github.com/acidanthera/WhateverGreen/blob/master/Manual/FAQ.Chart.md
- WhateverGreen unfair module source: https://github.com/acidanthera/WhateverGreen/blob/master/WhateverGreen/kern_unfair.cpp
  (local copy src/upstream-weg, commit 17a78749)
- WhateverGreen module gating, renames, gfxrst: https://github.com/acidanthera/WhateverGreen/blob/master/WhateverGreen/kern_weg.cpp ;
  boot-args: https://github.com/acidanthera/WhateverGreen/blob/master/README.md ; changelog (unfairgva 1.4.7, wegtree 1.3.5/1.3.9):
  https://github.com/acidanthera/WhateverGreen/blob/master/Changelog.md
- Shiki FAQ (not planned for macOS 11+, forceOfflineRenderer): https://github.com/acidanthera/WhateverGreen/blob/master/Manual/FAQ.Shiki.en.md
- Dortania DRM guide (FairPlay 1.x/2.x/3.x/4.x definitions, "DRM is broken for iGPU-only systems", ME certificate):
  https://dortania.github.io/OpenCore-Post-Install/universal/drm.html ; GPU buyers guide Intel:
  https://dortania.github.io/GPU-Buyers-Guide/modern-gpus/intel-gpu.html
- iGPU-only DRM "next to impossible", Apple ME customisation: https://www.tonymacx86.com/goto/post?id=2036962 ;
  osxlatitude admin: no Safari Netflix fix on Intel-graphics laptops: https://osxlatitude.com/forums/topic/16751-dell-vostro-5568-drm-fix-for-netflix-appletv-under-catalina/
- unfairgva=7 restoring Apple Music lossless/radio on iGPU hackintosh, Apple TV still failing on Sequoia (anecdotal):
  https://reddit.fabiomanganiello.com/r/hackintosh/comments/1g6x8oh/i_found_a_way_to_enable_apple_music_lossless_on ;
  Sonoma cMP Vega 56 TV+ failing: https://forums.macrumors.com/threads/macos-14-sonoma-on-unsupported-macs-thread.2391630/page-223
- Netflix on Mac (UHD needs Apple silicon or T2, HDCP 2.2): https://help.netflix.com/en/node/55764 ; 2020 T2 requirement:
  https://www.macrumors.com/2020/10/01/macs-need-t2-security-chip-4k-netflix-big-sur/ ; error codes:
  https://help.netflix.com/en/node/27451 (M7701-1003), https://help.netflix.com/en/node/118237 (S7701-1003)
- Tahoe Intel support list: https://everymac.com/mac-answers/macos-26-tahoe-faq/macos-tahoe-macos-26-compatbility-list-system-requirements.html ,
  https://tidbits.com/2025/06/12/the-real-system-requirements-for-os-26/

## Files
- `build/HPUnfair.kext`: staged kext. `src/`: HPUnfair.cpp, Info.plist, build.sh, upstream-weg/ (pinned WEG source + license).
- `tools/hpunfair-config.py`: config editor (add-kext | mask N | remove | status). `tools/drm-capture.sh`: test capture.
- `config-stage/`: redacted diffs of each step and ocvalidate results. `evidence/`: system facts. `SHA256SUMS`.
