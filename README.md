# HP ProBook 4 G1i 14 — OpenCore Hackintosh

HP ProBook 4 G1i 14 (Core Ultra 7 255H, Arrow Lake-H, Intel Arc 140T 8086:7D51, Intel AX211 CNVi) running macOS Tahoe 26.7.3 with OpenCore 1.0.8, SMBIOS MacBookPro16,2.

**PlatformInfo is blanked.** Generate your own serial, MLB, SystemUUID and ROM (e.g. with GenSMBIOS) before booting.

## Layout
- `EFI/` — OpenCore profiles: `OC` (default), `OCXE` (graphics variant), `OCSAFE`, `OCGOP` (fallbacks), `BOOT`.
- `docs/HP-NOTES.md` — full working log: what works, what doesn't, fixes and measurements.
- `kexts-src/` — sources and scripts for custom kexts/tools (HWPFix CPU power/HWP, XeGfx tuning, battery, EC wake, …).
- `patches/` — ForbiddenItlwm AWDL/AirDrop changes and XeGfx build-script change, as diffs against their upstream bases.
- `acpi/` — HP ACPI work (SSDT sources, DSDT fix sources).
- `tools/`, `scripts/` — helper scripts used during the build and testing.

## Status (2026-12-15)
- Works: boot, Arc 140T acceleration (XeGfx), Wi-Fi, Bluetooth, touchpad (polling), audio, battery.
- In progress: AirDrop over AWDL (channel-timed listener), lid sleep / deep idle, CPU power limits under macOS (HP firmware applies 17/25 W without Intel DTT), media GT (hardware video decode).

## Notes (2026-12-22)
- XeGfx 0.0.59 memory shrinker, live counters 2026-12-22 16:58: 28 passes, 995176 pages released (about 3.8 GB), 0 errors.
- DNS failed for about 25 s after wake while Tailscale was the primary resolver ("request queue full"). Turning off Tailscale DNS (`tailscale set --accept-dns=false`) fixed it: 0 DNS errors at the next wake. Tailnet short names stop resolving meanwhile.
- Known open issue: the RTL8168H Ethernet does not come back after wake (device ID reads 0xffffffff, 2 s delay). It started when `-rtlsleepl12` was added; the L1.2 exit is suspected, not proven.

See `docs/HP-NOTES.md` for details.
