# Stock kext upstream check, 2026-12-20

Scope: the third-party ("stock") kexts enabled in `EFI/OC` and `EFI/OCXE` Kernel/Add. Nothing is installed.
Baseline: `usb/kext-update-20261216` (full provenance audit 12-16). For every repo below, the default-branch
head and the latest release are **unchanged since 12-16**. The newest upstream commit of any of them is
VoodooI2C f8371ef (12-15). So the 12-16 verdicts still hold. Only the profile drift since then is new.

**Bottom line:** nothing upstream fixes anything on this machine. The only staged change with a reason is
NVMeFix 1.1.4 for **OC** (OCXE already runs it). Lilu and VirtualSMC are optional provenance refreshes.
There is no CpuTscSync wake/TSC fix upstream.

## Summary table

"stock" means byte-identical to an official artifact (binary sha256 equal; Info.plist equal semantically, because the
installed plists have CRLF line endings from the Windows-era `build_efi.py`).

| kext | installed (OC / OCXE) ver, bin sha256[:8] | origin | latest upstream (release / head) | relevant changes | verdict |
|---|---|---|---|---|---|
| Lilu | 1.7.3 e3f00df5 (both) | stock: Dortania CI 0515f40 (re-diffed today vs zip 261aebb9) | 1.7.2 (2026-03-20) / 05001c3 (12-05) | only CPU model constants TGL-H/ADL-N/RPL-H, and a leak fix in `MachInfo::readMachHeader`. No Arrow Lake change | **optional** update (staged) |
| VirtualSMC (core) | 1.3.9 bf91e954 (both) | stock: Dortania CI b5c62c2 | 1.3.8 (09-27) / ebea726 (12-06) | NCT6701D SuperIO only (desktop) | **optional** update (staged) |
| NVMeFix | OC 1.1.3 3e2632ea / OCXE 1.1.4 fd6e1047 | stock: OC = release 1.1.3; OCXE = Dortania CI de71dd7 | 1.1.3 / de71dd7 (1.1.4) | heap-overflow fix in `PM::initActivePM`. Reachable only with APST off (APST is on), so hygiene | **update OC only** (staged; same bundle as OCXE) |
| CPUFriend | 1.3.0 36c38976 | stock release 1.3.0 | 1.3.0 / 30c7733 (1.3.1 version bump) | none | keep |
| CPUFriendDataProvider | 1.0.1 (plist only) | our generated data | - | - | keep (never replace) |
| CpuTscSync | 1.1.2 e8d18986 | stock release 1.1.2 | 1.1.2 / 17db149 (1.1.3 version bump only) | **none**: no wake/TSC change, no open PR. Repo PRs last touched 2024 | keep (see TSC note) |
| AMFIPass | 1.4.1 4c35bc19 | OCLP binary (closed source) | OCLP payload still `AMFIPass-v1.4.1-RELEASE.zip` (last payload commit 10-28) | none | keep |
| IntelBluetoothFirmware (+IntelBTPatcher, disabled) | 2.5.3 397376f7 | Honor build = lshbluesky 8190bcc | lshbluesky v2.5.4 / 9c305e2 (12-05). OpenIntelWireless head a414375 is older | 2.5.4 = USB idle suspend | **skip**: 2.5.4 was the suspect of the 12-14 bluetoothd crash loop on 8087:0033 (`Can't obtain vendorID and productID`), reverted to 2.5.3 (HP-NOTES) |
| BlueToolFixup | 2.7.3 1f59a388 | stock: Dortania CI eea2846 (BrcmPatchRAM) | 2.7.2 / eea2846 | = head (includes 9fa6e54 `-btlfxa2dpcheck`) | keep (already latest; A2DP behaviour preserved) |
| AppleMCEReporterDisabler | 1.2 (plist only) | - | no upstream | - | keep |
| BrightnessKeys | 1.0.4 f4721018 | stock: Dortania CI 37bdf47 | 1.0.3 / 37bdf47 | = head | keep |
| RestrictEvents | 1.1.7 8a244c69 | stock: Dortania CI 9265e78 | 1.1.6 / 9265e78 | = head | keep |
| USBToolBox | 1.2.0 c5c8dc20 | stock release 1.2.0 | 1.2.0 / b9887b8 (CI only) | none | keep |
| UTBMap | 1.1 (plist only) | our generated map | - | - | keep (never replace) |
| VoodooI2C core | 2.9.1 9dc47153 | **modified** (Honor): official 5c0c99c + Arrow Lake 8086:7778 plist personality + 1-byte IC_CON 0x65->0x865 patch | v2.9.1 (2024) / f8371ef (12-15) | see the VoodooI2C note | **keep** (do not rebase now) |
| VoodooGPIO (in VoodooI2C) | OC 9d6667dc (Honor) / OCXE 4adf87a3 (our touchpad-irq build) | modified | fa247b0 (12-04) | #23 mask GPI_IE before clearing GPI_IS | not in scope: owned by the touchpad-irq kit (lead already filed 12-16) |
| VoodooI2CServices / VoodooInput (I2C) | 0dda7983 / 1.1.7 b20f06a6 | stock (Honor = CI 5c0c99c) | VoodooInput 1.1.6 / d897813 (1.1.7) | = head | keep |
| VoodooI2CHID | OC "1" 1ba930b0 (stock CI 5c0c99c) / OCXE 1.0.2 df7d3091 (**our** HP wake-contact-release fork on HID 2727793) | stock / modified | VoodooI2CHID 6333241 (12-02) | PTP #81/#82/#85/#86 | keep. OC lags OCXE. Bring OC to 1.0.2 through `usb/touchpad-wake-20261216`, not here |
| VoodooPS2Controller (+Keyboard/Mouse/Trackpad) | 2.3.8 be6f3aa9 (both) | stock: Dortania CI 7eab4a3 (12-16 audit: all binaries identical) | 2.3.7 / 7eab4a3 (2025-11) | = head | keep. Not replaced, so the e001->F20 mic-mute path (SSDT-HPFNKEYS) is untouched |

## Notes

**VoodooI2C (why no rebase now).** 5c0c99c..f8371ef has these changes:
- #586: TGL/ADL/RPL IDs.
- #587: corner secondary click.
- #589: `metaCast` in `getGPIOController`.
- #595: set the GPIO irq type before `getInterruptType`.
- #599: 51c6 touchpad.
- #601: addressed I2C transfer API.
- #602: Meteor Point 7F4C-7F4F, plus GPIO setup errors are now propagated.

None of them adds 8086:7778. #595 was judged not relevant on Intel in touchpad-wake-20261216: VoodooGPIOIntel already reports level type.
**ABI trap:** #587 appends `UInt16 external_buttons` to `VoodooI2CMultitouchEvent` (MultitouchHelpers.hpp). The HID satellite builds
that struct, and the core's NativeEngine reads it. A new core with our HID 1.0.2 (built on old 2727793 headers) would
read an uninitialised field, which gives spurious button state. So moving the core forces a coupled rebase of
three pieces:
- core: f8371ef + the Honor plist + the IC_CON patch.
- HID: 6333241 + our wake patch.
- VoodooGPIO: the touchpad-irq build.

That is real work for no fix this machine needs. Revisit when upstream matches 7778, or when a touchpad bug traces to one of these commits.

**CpuTscSync / 'Non-monotonic time' on wake.** Upstream has nothing new. The head is 17db149, a version bump. The open issues are
unrelated, and no PR has touched the repo since 2024. The analysis in `usb/tsc-panic-20261218` stands:
- The default tracepoint method writes TSC_ADJUST=0 only on CPU 0, after the rtc rebase.
- `-cputsclock` syncs all CPUs at the first `clock_get_calendar_microtime` after wake.

Vetting: both methods do one all-CPU `mp_rendezvous_no_intrs` per wake. This is existing behaviour. It is not on a timer, sysctl or hot path, and nothing new was introduced.
If the panic recurs with `-cputsclock`, the next step from that README is still to disable CpuTscSync. No upstream build helps.

**Lilu plugin compatibility (our custom plugins built on Lilu 1.7.x: ThinkBookHWPFix, HPECWake,
SMCHPSensors, BTLEAdvFixup, IntelHybridCores, CpuTopologyRebuild).** The 0515f40..05001c3 diff touches only
`kern_cpu.hpp` (three new enum entries with explicit values, so no renumbering), `kern_cpu.cpp` and `kern_mach.cpp`
(internal leak fix). OSBundleCompatibleVersion is still 1.2.0. **No rebuild is needed.**

Watch item: acidanthera/bugtracker#2572 (open). Lilu's shared 4 KiB trampoline pool (`TempExecutableMemorySize`) runs out
when many plugins route functions. Later `routeFunction`s then fail with `DisasmFailure` while the plugins report success.
Fix PR acidanthera/Lilu#108 (8 KiB on x86_64) is **open, not merged**. The array is a static member, so the fix does not
change the plugin ABI. This machine has about 15 Lilu plugins. Current evidence says it does not hit the limit:
- ioreg A2Status reports `targets=OK`.
- The BTLEAdv hooks report routed.

Still, the next plugin that adds routes could silently break a late hook. Take Lilu with #108 once it is merged (the Dortania CI build). No local build of an unmerged PR was done.

## Staged files (`SHA256SUMS`)

| dir | bundle | binary sha256 | source artifact (zip sha256 = dortania/build-repo `config.json`, builds branch, re-fetched 12-20) | profiles |
|---|---|---|---|---|
| NVMeFix/ | NVMeFix.kext 1.1.4 | fd6e1047f257dd492ca9636abd36a08569cb5fe3c0b7111d39373fabcb529263 | NVMeFix-de71dd7 `NVMeFix-1.1.4-RELEASE.zip` f9d04f2c… (identical to the OCXE bundle) | OC |
| Lilu/ | Lilu.kext 1.7.3 | 5ef86d5b44df5a8dcd12d406830c1bb45acaaec2ddbef3d64d5ac3e158ca2936 | Lilu-05001c3 `Lilu-1.7.3-RELEASE.zip` 3fd1655c… | OCXE, then OC (optional) |
| VirtualSMC/ | VirtualSMC.kext 1.3.9 | 21413d7868ebbac56d915f4d79808b0da813230b70e05dbf044ba3db6e621197 | VirtualSMC-ebea726 `VirtualSMC-1.3.9-RELEASE.zip` 362025ae… | OCXE, then OC (optional) |

All three are unmodified official CI bundles: the installed ones carry no local Info.plist changes, so there is nothing to carry over.
The zips are in `usb/kext-update-20261216/sources/`. Nothing in them was executed.
SMCBatteryManager (our HP fork) and the SMC* plugins are not touched. OCSAFE and OCGOP are not touched.

## Install (user; one change per boot; no sudo)
```
bash ~/hackintosh/usb/upstream-merge-20261220/stock/install-stock.sh status
bash ~/hackintosh/usb/upstream-merge-20261220/stock/install-stock.sh NVMeFix --dry-run
bash ~/hackintosh/usb/upstream-merge-20261220/stock/install-stock.sh NVMeFix          # OC only
# optional, each in its own boot, OCXE first:
bash ~/hackintosh/usb/upstream-merge-20261220/stock/install-stock.sh Lilu OCXE
bash ~/hackintosh/usb/upstream-merge-20261220/stock/install-stock.sh VirtualSMC OCXE
# then the same with OC after a good OCXE boot
```
For each run the script does the following:
- Checks the staged files against SHA256SUMS.
- Backs up the replaced bundle and config.plist to `~/hackintosh/backups/stock-20261220-<ts>-<kext>-<profile>/`.
- Replaces the bundle.
- Checks that the Kernel/Add entry exists and is enabled. It never edits config.plist.
- Checks the installed sha256.
- Runs `ocvalidate`.

No boot-args are added (boot-args are about 1009/1023 bytes).
Tested on a scratch copy of OC+OCXE with these steps: status, dry-run, NVMeFix OC, Lilu OCXE, a refusal of NVMeFix OCXE and of a profile-less Lilu, then two rollbacks.
The tree came back byte-identical, and ocvalidate reported "No issues found" at each step.

## Rollback
```
bash ~/hackintosh/usb/upstream-merge-20261220/stock/rollback-stock.sh          # undo the last install
bash ~/hackintosh/usb/upstream-merge-20261220/stock/rollback-stock.sh list
bash ~/hackintosh/usb/upstream-merge-20261220/stock/rollback-stock.sh <backup dir>
```
If a profile does not boot, pick the other OpenCore entry in the picker, then roll back.

## Verify after boot
- `kextstat 2>/dev/null | grep -E "NVMeFix|Lilu|VirtualSMC"`, and compare with `install-stock.sh status`.
- NVMeFix: the disk works, sleep/wake works, and `ioreg -l -w0 | grep -i NVMeFix` shows it attached.
- Lilu: plugin status is unchanged. Check that ioreg `A2Status` has `targets=OK`, that `BTLEAdvHookRouted = 1`, and that HWPFix/HPECWake/SMCHPSensors behave as before.
- VirtualSMC: battery %, sensors and fan readout work, and `pmset -g batt` works.

Proven vs speculative: the byte-identity of the artifacts and the unchanged upstream heads are proven (hashes, GitHub API).
"No functional effect" for Lilu/VirtualSMC is an inference from the diffs. None of these was load-tested.
