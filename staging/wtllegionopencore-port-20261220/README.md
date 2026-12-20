# WTLLegionOpenCore port review (2026-12-20)

Source: https://github.com/watchthelight-labs/WTLLegionOpenCore, cloned 2026-12-20 (only branch `main`, 15 commits, last 302fc8b 2026-11-26) into ~/hackintosh/downloads/wtllegion-20261220/repo. Nothing executed from it. Files read: config.plist, ACPI/*.dsl, scripts, README, CHANGELOG, docs/HOW-IT-WORKS.md.

## Result: nothing to take

Repo is a Lenovo Legion 5 15IAX10 (Arrow Lake-HX + RTX 5070) EFI. Its generic Arrow Lake fixes (MADT rewrite, PCHA/PCHS If->Scope patches, SBRG/PU2C Name->Method, RTC/AWAC, PLUG-ALT, EC+USBX, ProvideCurrentCpuInfo, CfgLock, SetApfsTrimTimeout 0, MCE reporter disable, CpuTscSync) are all already in our OC/OCXE (acpi-split kit, APIC.aml, SSDT-RTCAWAC, ...). The rest is NVIDIA, MediaTek, ITE keyboard or Legion-USB specific.

Only candidate examined in depth: SSDT-FIXSHUTDOWN (clear xHCI PME at S5, needs `_PTS` -> `ZPTS`). HP `_PTS` exists (acpi-dump/dsl/dsdt.dsl:51188) and nothing in HP-NOTES shows Shut Down restarting the machine, so no symptom to fix. Not staged. If Shut Down ever reboots: write a Darwin-gated wrapper adapted to the HP xHCI path (\_SB.PC00.XHCI after our acpi-split scope patches), after checking PME fields exist (grep PMEE in dsdt.dsl found none in the DSDT; would be in an SSDT).

## Config diff (OCXE and OC vs theirs)
Differences are listed with verdicts in verdicts.tsv. All skips. Notable: PanicNoKextDump (cosmetic), EnableVectorAcceleration (no symptom), WriteFlash false (would break Startup Disk persistence), LauncherOption Full (would reorder Windows boot), CML CPUID spoof (would cap idle at PC2).

## Evidence / test status
Static comparison only (plistlib diff of Booter/Kernel/Misc/UEFI/NVRAM/DeviceProperties/ACPI; kext lists; DSDT grep). No SSDT/config produced, so no iasl/ocvalidate run. Nothing installed or booted.

No risk/rollback: nothing staged. Not covered: the org's other repos (WTLWireless, LegionCpuPower, WTLIntelGfx ...) are separate repos outside this one.
