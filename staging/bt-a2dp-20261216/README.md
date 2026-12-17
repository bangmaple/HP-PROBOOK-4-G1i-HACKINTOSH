# AirPods: no sound in A2DP (stereo), sound only in hands-free — 2026-12-16

Machine: HP ProBook 4 G1i, Intel CNVi BT 8087:0033, macOS 26.7.3 (25G342), AirPods Pro (PID 0x2024, fw 9B47).
Kexts at diagnosis: IntelBluetoothFirmware 2.5.3, BlueToolFixup 2.7.3 (REL-2026-03-20, sha e11fc029…), BTLEAdvFixup 0.9.13 (-btleadv), IntelBTPatcher disabled.

## Root cause (proven from this machine's logs + bluetoothd disassembly)

1. Every A2DP start logs `bluetoothd [Server.A2DP] Failed to read BT clock` (33x in 30 min, once per AVDTP_Start).
   AVDTP itself works: SBC, AAC and the Apple vendor codec are found, `Selected preferred codec AVDTP_CODEC_APPLE_AACELD (0x80ff)`,
   `A2DP configured at 48.0 KHz. Codec: AAC-ELD`, `Received START - ACCEPT`, `OPEN -> STREAMING`.
2. About 3 s later the AirPods themselves send `Received SUSPEND - COMMAND` (they get no usable audio), and once (18:09) bluetoothd
   logged 154x `L2CAP Write in progress` + `A2DP packet flushed: Audio Queue full`.
3. Hands-free works: `OI_HciIfc_EnableSCO_USB airMode CVSD`, ISOC opened, audio heard. SCO does not use the BT-clock path.
4. In `/usr/sbin/bluetoothd` (x86_64, 25G342) the code at `0x10045812c` calls the read-clock helper. Then
   `0x10045813d: test r14d,r14d; je …` sends any failure to the "Failed to read BT clock" log and **skips the call at 0x100458187**
   (the fast-connect audio bring-up). The byte pattern `45 85 F6 74 25 48 8D 05 ?? ?? ?? ?? 48 8B 18` appears **exactly once** in this
   binary (page offset 0x13d). That is the gate that upstream BlueToolFixup commit 9fa6e54 patches.
5. This matches the community report OpenIntelWireless/IntelBluetoothFirmware#462 ("No audio output on AirPods Pro 2"). In that report,
   setting the output to 8 kHz (the call profile) works and music quality does not, on many Intel cards, from Ventura to Sonoma.

Fix: upstream acidanthera/BrcmPatchRAM `9fa6e54` ("BlueToolFixup: Add Fast-Connect A2DP patch to fix 'Connected but No Sound' issue
for third-party controllers on Apple Headphones", #38, 2026-12-06), released as 2.7.3 eea2846. It is opt-in with the boot-arg
**`-btlfxa2dpcheck`**: `test r14d,r14d; je` becomes `xor r14d,r14d; jmp`, so bluetoothd always takes the success path. The installed
Honor 2.7.3 does not have it (the string `-btlfxa2dpcheck` is missing). Diff of strings and Info.plist: only the a2dpcheck patch and the build date. Otherwise
it is the same 2.7.3, so the swap is drop-in.

Not the cause (checked): Wi-Fi coex (bluetoothd sends normal coex configs, no desense or BT-load errors tied to the silence),
IntelBluetoothFirmware version (fw "v16789 c16789" loads, ACL/AVDTP signalling works), the AirPods pairing record (connects, battery, AACP OK).
Unrelated noise: coreaudiod `HALS_IOA1Engine::EndWriting 0xE00002EE` (kIOReturnIsoTooOld) comes from VoodooHDA, which another agent owns.

## Files
- `kext/BlueToolFixup.kext`: Dortania build of BrcmPatchRAM 2.7.3 eea2846, unmodified. The zip sha256
  `6ab8eca1…67e7e` matches dortania/build-repo `config.json` (BrcmPatchRAM eea2846 release hash). Binary sha256 `1f59a388…5700e`.
  This is not rebuilt locally. The Dortania CI artifact is used because its hash is publicly pinned. `source/` has the zip and the upstream patch.
- `install-bluetoolfixup.sh install|rollback|status [OC|OCXE|both]`: swaps the kext and backs up the old one to `installed-backup/<P>/`. Runs ocvalidate. Does not touch config.plist.
- `bootarg-a2dpcheck.py add|remove|show [OC|OCXE|both] [--apply]`: inserts `-btlfxa2dpcheck` after `-btleadv` (not at the tail). Dry run by default.
  It backs up the config, refuses ≥1015 bytes and runs ocvalidate. Current length: OC 573→589, OCXE 597→613.
- `capture-a2dp.sh <label>`: read-only guided test (A2DP → hands-free → A2DP with afplay and timestamped marks). Collects redacted logs and writes `verdict.txt`.
- `optional-disable-aaceld.sh on|off|status`: speculative fallback, see step 3.
- `SHA256SUMS`

## What to try (least invasive first, one change per boot)
0. Baseline (optional, no change): `zsh capture-a2dp.sh before`. Expect `Failed to read BT clock` ≥1 and AirPods SUSPEND.
1. **Primary fix (one boot):** `zsh install-bluetoolfixup.sh install OCXE`, then `python3 bootarg-a2dpcheck.py add OCXE --apply`. Boot OCXE.
   - Verify within ~1 h of boot (the kernel log rolls over):
     `/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS "a2dpcheck"' --style compact`
     should show `bluetoothd Read Clock workaround enabled` and `patched fast-connect A2DP BT-clock gate (macOS 14+) in /usr/sbin/bluetoothd`.
     If it says "no known FastConnect Gate pattern was seen yet", the patch did not apply.
   - Then `zsh capture-a2dp.sh after`: A2DP heard = y, `Failed to read BT clock: 0` (the patched jump skips that log), no remote SUSPEND.
   - If it is good, do the same for OC: `install-bluetoolfixup.sh install OC` and `bootarg-a2dpcheck.py add OC --apply`.
2. If it still fails, toggle the AirPods off/on or re-pair them. bluetoothd caches a route per device, and the patch hits the fast-connect reconnect path.
3. Speculative, only if 1 did not help: `zsh optional-disable-aaceld.sh on` (sudo), then reconnect the AirPods.
   bluetoothd then reads bool `A2DP/DisableAACELD` from `com.apple.MobileBluetooth.debug` (found by disassembly; untested). It should then pick AAC/SBC instead of Apple AAC-ELD.
   Check with `log … | grep 'Selected preferred codec'`. Undo: `optional-disable-aaceld.sh off`.
4. Not recommended for this bug: IntelBluetoothFirmware 2.5.4 (lshbluesky) only adds USB idle suspend (`ibtidle=0` disables it), and it was the suspect for the
   earlier bluetoothd crash loop. Re-enabling IntelBTPatcher conflicts with BTLEAdvFixup USB hooks. No ForbiddenItlwm coex flags are implicated.

## Rollback
- Boot-arg: `python3 bootarg-a2dpcheck.py remove OCXE --apply` (or `both`). The kext alone is inert without the boot-arg.
- Kext: `zsh install-bluetoolfixup.sh rollback OCXE` (restores sha e11fc029…).
- If the system does not boot: pick the OC entry (unchanged) or OCSAFE. Config backups are in `~/hackintosh/backups/config-<P>-btlfxa2dpcheck-*.plist`.

## Proven vs speculative
- Proven: the read-clock failure on every A2DP start, the AirPods suspending the stream, HFP working, the gate pattern present once in this bluetoothd, and that the patch targets exactly that gate.
- Not yet proven on hardware: that forcing the success path makes A2DP audible here. Upstream reports it does for Intel BT and AirPods.
- Speculative: the DisableAACELD preference key and domain.
