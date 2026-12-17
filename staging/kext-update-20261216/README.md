# Kext update audit 2026-12-16 (upstream/community kexts, OCXE)

Scope: the upstream/community kexts in EFI/OCXE (not XeGfx*, ForbiddenItlwm/AirportItlwm, S0ixStandby,
HPECWake, ThinkBookHWPFix, IntelHybridCores, ArlDmic, DeepIdleInputWake, SMCHPSensors, VoodooHDA_BL;
Bluetooth kexts were handed to the Bluetooth agent mid-task). Nothing is installed. Everything here is staged.

**Bottom line:** almost everything we ship is already the latest code. Only two updates do anything on this
machine, both small. The rest are optional provenance/hygiene refreshes.

## Updates staged (one group per boot, OCXE only)

| group | kext | installed ver / sha256 | new ver / sha256 | source commit | why | risk |
|---|---|---|---|---|---|---|
| input | VoodooI2CHID | 1 (Honor build) / 1ba930b0 | 1 / c80eff98 | VoodooI2CHID 6333241 (VoodooI2C f8371ef, Dortania CI) | PTP fixes: button routing by HID usage (#81), surface+button function-switch report (#82), use the device's own valid HID descriptor (#85), PTP latency mode normal (#86) | low-medium |
| input-idle (alternative to input) | VoodooI2CHID | 1 / 1ba930b0 | 1.0.1d1 / ed6aaf63 | 6333241 + `vi2chid-idle-poll.patch` (local CLT build, reproducible) | the same as input, plus: in polling mode, stop the 5 ms (200 Hz per device) poll that ran forever until the first touch of the boot. It now runs 30 s, then 50 ms | low-medium |
| misc | NVMeFix | 1.1.3 / 3e2632ea | 1.1.4 / fd6e1047 | de71dd7 (Dortania CI) | heap overflow fix in PM::initActivePM. Only reachable with APST off, and APST is on here, so hygiene only | very low |
| core (optional) | Lilu | 1.7.3 (Honor, 0515f40) / e3f00df5 | 1.7.3 / 5ef86d5b | 05001c3 (Dortania CI) | only new CPU model IDs (TGL-H, ADL-N, RPL-H) and an analyzer fix. No Arrow Lake change. Replaces a third-party build with the official CI one | very low |
| core (optional) | VirtualSMC | 1.3.9 (Honor, b5c62c2) / bf91e954 | 1.3.9 / 21413d78 | ebea726 (Dortania CI) | matches the VirtualSMC SDK our SMCBatteryManager fork is built on. Only upstream change: NCT6701D SuperIO | very low |
| core (optional) | SMCProcessor | 1.3.9 / dcf73867 | 1.3.9 / 686036dd | ebea726 | no code change (official rebuild) | very low |
| core (optional) | SMCLightSensor | 1.3.9 / b3aca78c | 1.3.9 / f94bb3d5 | ebea726 | no code change | very low |
| core (optional) | SMCSuperIO | 1.3.9 / 47cb7faa | 1.3.9 / 58c3d7de | ebea726 | NCT6701D detection only (desktop chip). The generic-EC fan path is unchanged. The installed Info.plist has no local edits (diffed) | low |

The per-kext details are in `kexts/<name>/INFO.txt`: version, sha256, commit, artifact and changelog.
SMCBatteryManager (our HP fork 1.3.10d5) is **not** touched by `core`.

### What's worth it
1. **input-idle** (or **input**). This is the only update with a user-visible effect: Precision Touchpad
   protocol fixes, plus, for input-idle, a lower polling cost. Upstream VoodooI2CHID still polls both I2C devices
   every 5 ms until the first multitouch event of the boot. The timestamp is global, so if you boot and use only an
   external mouse/keyboard, the pad and touchscreen are read 400 times/s forever. After any touch upstream already
   drops to 50 ms when idle. The patch only makes the untouched case use that same 50 ms rate after 30 s of uptime.
   Expected effect: about 400 fewer kernel wakeups/s in that scenario, and none when the pad was touched. It is not
   the main idle blocker (see usb/touchpad-idle-20261215).
2. **misc** (NVMeFix 1.1.4): harmless memory-safety fix, take it whenever.
3. **core**: optional. No functional change for this machine. It only replaces Honor's builds with official
   acidanthera CI builds of current master (the same Lilu 05001c3 / MacKernelSDK 3f75008 our SMCBM fork uses).

### Recommended install order (one per boot, OCXE first; EFI/OC stays the fallback)
1. `bash install.sh misc`: NVMeFix (trivial; proves the workflow).
2. `bash install.sh input-idle`, or `input` if you'd rather have the unmodified official build.
   Don't combine it with the touchpad-irq step in the same boot. The two are compatible (that kit only
   replaces VoodooGPIO inside VoodooI2C.kext), but test one at a time.
3. `bash install.sh core` (optional).
After several good OCXE boots, copy the same bundles to EFI/OC by hand (or ask the main session).

## Usage
```
bash ~/hackintosh/usb/kext-update-20261216/install.sh status              # installed vs staged per kext
bash ~/hackintosh/usb/kext-update-20261216/install.sh misc --dry-run      # preview
bash ~/hackintosh/usb/kext-update-20261216/install.sh misc                # install a group (no sudo)
bash ~/hackintosh/usb/kext-update-20261216/rollback.sh                    # undo the last install
bash ~/hackintosh/usb/kext-update-20261216/rollback.sh list               # list backups
bash ~/hackintosh/usb/kext-update-20261216/rollback.sh <backup dir>       # restore an older state (e.g. before the first group)
```
install.sh steps:
1. Checks the staged files against `SHA256SUMS`.
2. Backs up all of `EFI/OCXE/Kexts` plus `config.plist` to `~/hackintosh/backups/kext-update-20261216-<ts>-<group>/`.
3. Replaces the bundles.
4. Checks `Kernel/Add`. All bundle paths and executables are unchanged, so no config.plist edit is expected. It
   would only fix an ExecutablePath and never adds entries.
5. Checks the installed sha256 and runs `ocvalidate`.

rollback.sh restores in place with `rsync --delete`, because OCBOOT has only about 30 MB free. It first saves the
current state as `prerollback-*`. To undo several groups, pass the backup of the first one.

Tested on a scratch copy of EFI/OCXE: `misc --dry-run`, then `core`, then `input-idle`, then `status`, then
rollback twice. The final tree was byte-identical to the live OCXE and ocvalidate reported "No issues found"
at each step. MinKernel/MaxKernel are empty for all of these entries, which is fine.

## Verify after boot
- `kextstat 2>/dev/null | grep -E "Lilu|VirtualSMC|SMC(Processor|LightSensor|SuperIO|BatteryManager)|NVMeFix|VoodooI2CHID"`
  and compare the sha256 with `bash install.sh status`.
- input: touchpad move, tap, click, two-finger scroll, three-finger gestures, physical click and its left/right
  areas, and the touchscreen tap. `ioreg -l -w0 | grep -E '"IOName" = "(SYNA3135|ELAN2513)"'`.
  For input-idle, use an external mouse only for 1 min after boot and compare kernel_task idle wakeups with
  `top -l 2 -s 5 -o idlew -stats pid,command,idlew | grep kernel_task`.
- core: battery %, time remaining, fan/temperature sensors in iStat/Stats, `pmset -g batt`. Log check:
  `/usr/bin/log show --last boot --predicate 'eventMessage CONTAINS[c] "VirtualSMC" OR eventMessage CONTAINS[c] "Lilu"' | grep -i -E "fail|error" | head`.
- misc: `ioreg -l -w0 | grep -i -E '"NVMeFix|APST'`. The disk works and sleep/wake works.

## Inventory (EFI/OCXE, 2026-12-16): origin and upstream status
| kext | ver | binary sha256 (first 16) | origin (proven by hash) | upstream latest release / default-branch commit | status |
|---|---|---|---|---|---|
| Lilu | 1.7.3 | e3f00df5aca98c70 | official Dortania build of 0515f40, shipped in the Honor repo (byte-identical) | 1.7.2 (2026-03-20) / 05001c3 (2026-12-05) | CPU IDs only since. Optional (core) |
| ECEnabler | 1.0.6 | af2a3a6790a37f5b | official release 1.0.6 (averycblack/ECEnabler) | 1.0.6 / 29dcde7 (2025-06-13) | current |
| CPUFriend | 1.3.0 | 36c3897684642942 | official release 1.3.0 | 1.3.0 / 30c7733 "Bump version" | current (1.3.1 is a version bump only) |
| CPUFriendDataProvider | 1.0.1 | plist-only | local tuned data | - | kept as is |
| CpuTscSync | 1.1.2 | e8d189862cf81fb1 | official release 1.1.2 | 1.1.2 / 17db149 "Bump version" | current |
| AMFIPass | 1.4.1 | 4c35bc196d35c69b | Honor repo (= OCLP binary, closed source) | 1.4.1 is the latest known | current |
| AppleMCEReporterDisabler | 1.2 | plist-only | - | - | no update exists |
| BrightnessKeys | 1.0.4 | f47210181030a600 | Dortania build of master 37bdf47 (identical) | 1.0.3 / 37bdf47 | current |
| CpuTopologyRebuild | 2.2.1 (A2 flat) | 60acc39d6571b918 | local fork: Honor A2 2.2.0-a2-hwp + ctrsmt=off flat patch | Honor A2 source unchanged since 2026-12-08 (sha a10fde1c identical); b00t0x 2.0.2 (2025-02) is older | keep ours |
| NVMeFix | 1.1.3 | 3e2632eaf09c6cb8 | official release 1.1.3 | 1.1.3 / de71dd7 (2026-12-06, 1.1.4) | update (misc) |
| RestrictEvents | 1.1.7 | 8a244c696234c4ae | Dortania build of master 9265e78 (identical) | 1.1.6 / 9265e78 | current |
| VirtualSMC | 1.3.9 | bf91e9542b86c20a | official Dortania build of b5c62c2, shipped in the Honor repo (byte-identical) | 1.3.8 / ebea726 (2026-12-06) | NCT6701D only since. Optional (core) |
| SMCBatteryManager | 1.3.10d5 | 3f1d0a7fe521541a | local HP fork on ebea726 (src/battery-info, smcbm-hp-1.3.10d5.patch) | - | keep (reviewed, see below) |
| SMCLightSensor / SMCProcessor / SMCSuperIO | 1.3.9 | b3aca78c / dcf73867 / 47cb7faa | official Dortania build of b5c62c2 (byte-identical) | ebea726 | optional (core) |
| USBToolBox | 1.2.0 | c5c8dc205a079ee3 | official release 1.2.0 | 1.2.0 / b9887b8 (2025-06) | current |
| UTBMap | 1.1 | plist-only | local map | - | kept |
| VoodooI2C core | 2.9.1 | 9dc47153b2dec912 | official 5c0c99c binary + Honor 1-byte IC_CON patch + 7778 plist personality | 2.9.1 / f8371ef (2026-12-15) | **keep Honor's**: upstream still doesn't match 8086:7778 (#602 adds 0x7F4C only) |
| VoodooGPIO | 1.1 | 9d6667dc19b18a58 | Honor build (INTC105E, boot IRQ clear) | fa247b0: up to Alder/Raptor Lake only | keep (touchpad-irq kit owns the IRQ work) |
| VoodooI2CServices / VoodooInput (I2C) | 1 / 1.1.7 | 0dda7983 / b20f06a6 | Honor build | - / VoodooInput d897813 (1.1.7) | no relevant change |
| VoodooI2CHID | 1 | 1ba930b05d5c786b | official Dortania build of VoodooI2C 5c0c99c (byte-identical; pre-#81) | VoodooI2CHID 6333241 (2026-12-02) | **update (input / input-idle)** |
| VoodooPS2Controller (+Keyboard/Mouse/Trackpad/VoodooInput) | 2.3.8 | be6f3aa9dc889544 | Dortania build of master 7eab4a3 (all binaries identical) | 2.3.7 / 7eab4a3 (2025-11) | current |
| RealtekRTL8111 | 3.0.4 | a9a99d105518bf2e | official release V3.0.0 (build 3.0.4) | v3.0.0 / a3dad34 (2025-12) | current |
| IntelBluetoothFirmware / IntelBTPatcher | 2.5.3 | 397376f7 / ddef8d04 | Honor build | OpenIntelWireless master is 2.5.0 (a414375) | handed to the BT agent |
| BlueToolFixup | 2.7.3 | e11fc0299c230e71 | Honor build of 6538902 (REL-273-2026-03-20) | 2.7.2 / eea2846 (2026-12-06) | handed to the BT agent (see note) |
| BTLEAdvFixup | 0.9.13 | 6b51add393c1bc77 | official ForbiddenItlwm 0.7.0-beta.4 Tahoe asset (identical) | v0.7.0-beta.4 = latest commit d11dfc9 | handed to the BT agent |

**Bluetooth note (for the BT agent):** BlueToolFixup master eea2846 (Dortania CI build, zip sha256 6ab8eca1e347…,
in ~/hackintosh/downloads/dortania-20261216/) adds commit 9fa6e54. It is an **opt-in** Fast-Connect A2DP gate
patch, boot-arg `-btlfxa2dpcheck`, for the "connected but no sound" problem with Apple W1/H1/H2 headphones on Intel
BT (IntelBluetoothFirmware#462). The installed Honor 2.7.3 does not have it: the patch bytes and the string are
absent. That matches the reported "AirPods silent in A2DP, hands-free works".

Regressions: the commit lists after these commits show no reverts or follow-up fixes. The issue trackers were NOT
searched in depth (unauthenticated GitHub API budget). These commits are only 1-10 days old, so treat them as
fresh.

## Honor-change audit (standing rule: carry custom/fork changes onto the new base, never drop-in)
Method: each installed Honor binary was compared with the official acidanthera/VoodooI2C CI build (dortania/build-repo)
of the commit it was built from. The zip sha256 matched Dortania's published hash for each. The bundles were then
compared byte for byte and the Info.plists semantically. Evidence zips are in `sources/honor-base-evidence/`.

| kext (installed sha) | Honor base | official base build (binary sha) | Honor changes found | carried to new build? |
|---|---|---|---|---|
| Lilu (e3f00df5) | 0515f40 | Lilu-0515f40 zip 261aebb9 (e3f00df5) | **none**: binary identical, Info.plist identical | nothing to carry; new = official 05001c3 build |
| VirtualSMC (bf91e954) | b5c62c2 | VirtualSMC-b5c62c2 zip 0d020ad3 (bf91e954) | **none** | nothing to carry; new = official ebea726 |
| SMCProcessor (dcf73867) | b5c62c2 | same zip (dcf73867) | **none** | same |
| SMCLightSensor (b3aca78c) | b5c62c2 | same zip (b3aca78c) | **none** | same |
| SMCSuperIO (47cb7faa) | b5c62c2 | same zip (47cb7faa) | **none** | same |
| VoodooI2CHID (1ba930b0) | VoodooI2C 5c0c99c (2025-11-26) | VoodooI2C-5c0c99c zip (1ba930b0) | **none** | nothing to carry; input = official 6333241, input-idle = 6333241 + our idle patch (local reproducible build ed6aaf63) |
| VoodooI2CServices / VoodooInput (0dda7983 / b20f06a6) | 5c0c99c | same zip (identical) | none | not updated |
| VoodooI2C core (9dc47153) | 5c0c99c (dbb7865e) | same zip | **yes**: (1) Info.plist personality `VoodooI2CPCIArrowLakeController` (IOPCIMatch 0x77788086&0xFFFCFFFF, I2CClkRate 133 MHz, SCL/SDA fall 208/171 ns, SDA hold 42 ns); (2) one-byte binary patch in `VoodooI2CControllerDriver::start`: DW IC_CON master config 0x65 -> 0x865 (sets bit 11 = Linux `DW_IC_CON_BUS_CLEAR_CTRL`) | **core NOT updated** (kept as installed). Moving the core to upstream later must re-apply both changes |
| VoodooGPIO (9d6667dc) | Honor self-build: upstream 733dc80 + `0001-voodoogpio-intel.patch` + `0002-voodoogpio-boot-irq-init.patch` (Honor repo components/07-*/patches/gpio-intc105e) | - | yes (INTC105E MTL-P table, boot IRQ clear) | NOT updated (owned by the touchpad-irq kit) |

Conclusion: none of the staged kexts drops an Honor change. The only Honor-modified pieces (VoodooI2C core,
VoodooGPIO, CpuTopologyRebuild A2) are not replaced by this kit. Because Lilu, VirtualSMC and VoodooI2CHID
had no Honor changes, the installed binaries are themselves official CI artifacts, and the matching artifact for
the new commit is the official CI build (pinned by hash). I did not do local CLT rebuilds of Lilu/VirtualSMC:
they would only swap an Xcode CI binary for a less faithful one, with nothing to cherry-pick.

## Build provenance and reproducibility
- Official artifacts: dortania/build-repo, the acidanthera CI used by OCLP and the Dortania guides. The zip
  sha256 values match `config.json` on the `builds` branch: Lilu 3fd1655c…, VirtualSMC 362025ae…, NVMeFix
  f9d04f2c…, VoodooI2C c2e20945…. Copies are in `sources/`. Acidanthera kexts are unsigned by design, as are
  the installed ones.
- Several installed binaries are byte-identical to Dortania builds of current master: BrightnessKeys,
  RestrictEvents and VoodooPS2. So "Honor dev build" and "official CI" are the same pipeline where hashes match.
- Local build (VoodooI2CHID-idle): `sources/build-vi2chid.sh` (Apple clang 21.0.0 clang-2100.1.1.101, MacKernelSDK
  3f75008, VoodooI2C f8371ef / VoodooI2CHID 6333241, `-ffile-prefix-map`, `-no_uuid`, `strip -x`). Two builds
  gave the same binary ed6aaf63…. No Xcode is on this machine, so it can't be byte-compared with the Xcode-built
  Dortania binary. Instead: Info.plist personalities/OSBundleLibraries are identical, imports are a subset of the
  Dortania build's (minus stack-protector), the class/metaclass set is identical, and every VoodooI2C import
  resolves against the installed Honor core. The patch constant is present in the binary.
- Lilu SDK consistency: all new Lilu plugins (VirtualSMC family, NVMeFix) are CI builds of master made against
  Lilu master, and our SMCBatteryManager fork uses Lilu 05001c3 + MacKernelSDK 3f75008. Every OSBundleLibraries
  requirement was checked: new kexts against installed or new providers, and installed dependents (SMCBM,
  SMCHPSensors, CPUFriend, …) against new Lilu 1.7.3 (compat 1.2.0) and VirtualSMC 1.3.9 (compat 1.0). All OK.

## Code review of local forks in scope
- **SMCBatteryManager 1.3.10d5 (HP fork).** Every charge-control path runs under `mainLock`. That covers
  `checkDevices` from the poll, the ACPI notify and wake, plus a dedicated thread_call for SMC key writes.
  State reads use `stateLock`. Psys uses `rdmsr_carefully` (fault-safe) on package-scope MSR 0x64D, rate-limited
  to 2 Hz, under a simple lock, with no allocation inside. No new timers; the existing poll timer is unchanged.
  A refused CHGI is not retried every poll. **No change made.** Cosmetic: the Lilu banner shows "REL-131", because
  MODULE_VERSION 1.3.10d5 gets truncated to 3 digits.
- **CpuTopologyRebuild A2 2.2.1.** The flat patch is minimal and only active with `ctrsmt=off`. Periodic work:
  none, only two one-shot thread_calls (5 s, 20 s) and one boot-time `mp_rendezvous_no_intrs` for the HWP 0x774
  refresh, guarded by CPUID.06H:EAX[7] and IA32_PM_ENABLE. The kernel offsets are hard-coded for Darwin 25.6.0
  but prologue-verified, so a future 26.7.x security update makes them fail cleanly ("FAIL_PAT"), not misbehave.
  After any macOS update, check the `A2Status` ioreg property. **No change made.**
- **VoodooI2CHID (upstream code, shipped by us).** The 5 ms forever-poll before the first touch is fixed in
  input-idle. Not changed, noted: `simulateInterrupt` does `IOSleep(1)` on the work loop on every poll after the
  first touch, and the touch timestamp is global, so while you use the pad the touchscreen also polls at 2 ms.
  Both are upstream design; the IRQ mode in the touchpad-irq kit removes them.

## Forks considered (survey 2026-12-16: GitHub pages, WebSearch, forums)
Verdict: **no fork brings a concrete benefit that justifies swapping a kext.** Nothing was built from a fork.

| kext | fork / source | last activity | adds | covers our HW? | verdict |
|---|---|---|---|---|---|
| VoodooI2C | upstream master https://github.com/VoodooI2C/VoodooI2C | f8371ef 2026-12-15 | #602 7F4C-7F4F (ARL-HX "Meteor Point" PCH), #595 GPIO irq type, metaCast fix, IOPCIFamily D0 rework (054d5d1) | no 8086:7778 | not yet: keep Honor 2.9.1 core |
| VoodooI2C (codeless) | https://github.com/watchthelight-labs/WTLI2CArrowLake | 9 commits, 2 stars | plist for 7F4C-7F4F/7F7A-7B, polling | no (HX IDs) | no |
| VoodooI2C plist + VoodooGPIO | https://github.com/wqhqq1/Thinkbook16-G7p-kexts | b2d1846 2026-11-14, 2 stars | 7778 plist on 2.9.1; INTC105E `VoodooGPIOMeteorLakeP` generated from Linux pinctrl-meteorlake (base upstream 44fc744) | yes | the same thing we run; useful as a reproducible build recipe (commit ef30db3) |
| VoodooI2C | https://github.com/amane1234/VoodooI2C_APIC | 2 stars | APIC pins >0x2F, Linux quirks (untested) | no | no |
| VoodooI2C | https://github.com/Movesxml/VoodooI2C | n/a | ADL/RPL (now upstream #586) | no | no |
| VoodooGPIO | upstream https://github.com/VoodooI2C/VoodooGPIO | fa247b0 2026-12-04 | #18 IRQ improvements (717ab2a), #23 mask GPI_IE before clearing GPI_IS (7c086e2); open PR #24 Meteor Point-S | no INTC105E | **see recommendation below** |
| VoodooGPIO | https://github.com/blackrion/hackintosh-matebook14-tahoe | 2026-12 | INTC1083 (MTL-H) builder | no (INTC1083) | reference only |
| VoodooI2C | https://github.com/sortedcord/MotoBook60Pro-Hackintosh-EFI | n/a | 7778 via LakeController + forced polling | 7778, polling only | worse than ours |
| IntelBluetoothFirmware | https://github.com/lshbluesky/IntelBluetoothFirmware | 9c305e2 2026-12-05, 81 stars, 11 ahead/0 behind OpenIntelWireless | Tahoe IntelBTPatcher, BLE fixes, BlazarU fw (by the Honor author); 2.5.4 = USB idle suspend (`ibtidle=0` disables) | 8087:0033 works on 2.5.3 | **our 2.5.3 = this fork's 8190bcc**; handed to the BT agent |
| IntelBluetoothFirmware | https://github.com/Leaf-lsgtky/IntelBluetoothFirmware | 0 stars | LE data length fix (already in lshbluesky) | - | no |
| CpuTopologyRebuild | upstream https://github.com/b00t0x/CpuTopologyRebuild | fe58fd8 2025-02 (stale) | ARL "experimental"; issues #24/#28/#29 open (285H freezes) | no working ARL-H 6P+8E+2LPE | keep our A2 fork |
| CpuTopologyRebuild | https://github.com/conversun/CpuTopologyRebuild | 2026-11 | identical to upstream (0/0) | - | no |
| VirtualSMC/SMCBatteryManager | acidanthera master | ebea726 2026-12-06 | NCT6701D only | - | no HP/16-bit-EC fork exists; keep our HP fork |
| ECEnabler | https://github.com/averycblack/ECEnabler | 1.0.6 | - | - | only fork lirilarp/ECEnablerPull (2024-12): no |
| VoodooPS2 | acidanthera master 7eab4a3 (= installed) | 2025-11 | FocalTech fork n/a | - | no |
| RealtekRTL8111 | Mieze master a3dad34 (= installed) | 2025-12 | rpeshkov fork: no Tahoe work | - | no |
| NVMeFix / USBToolBox | upstream | 2026-12 / 2025-06 | - | - | no forks |

**Recommendation for the touchpad-irq owner (not built here: that kit owns VoodooGPIO):** our VoodooGPIO source
base 733dc80 (Honor, and touchpad-irq 1.1.1 4adf87a3) predates upstream 717ab2a (#18 IRQ improvements) and
7c086e2 (#23: on disable, mask GPI_IE *before* clearing GPI_IS so a level-triggered line can't re-latch; this is
exactly the stuck/storm class of bug seen on 12-14). Porting the INTC105E pin table onto upstream fa247b0, or
cherry-picking #23, is the one fork-derived change with a concrete benefit. Risk: medium (interrupt mode).
