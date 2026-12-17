# Recommended install order (one change per boot)

Rules: back up `config.plist` to `~/hackintosh/backups/` before each step, apply to **both** EFI/OC and EFI/OCXE,
run ocvalidate, reboot, run that step's verify, write a dated line in HP-NOTES.md. Don't put a step in the same boot
as another agent's change (AirDrop `awdl-stage.sh`, video gates, HWPFix), or a failure can't be traced to its cause.
Rescue path for every step: F9 -> OCGOP or OCSAFE (both untouched), then that step's rollback.

| Boot | Step | Owner | Command (summary) | Verify | Rollback |
|---|---|---|---|---|---|
| 0 | *already pending:* system-wide HW decode (vt-oop gate + flag set 04:07) | video agent | nothing to do: the next reboot tests it | `bash ~/hackintosh/usb/arc-xegfx/install-video-system.sh status` -> "VT nub: present"; Safari HEVC | `install-video-system.sh gate off` |
| 1 | External HDMI mirror (P1) | this audit | HDMI monitor connected before power-on; `sudo nvram 7C436110-AB2A-4BBB-A880-FE41995C9F82:xegfx-disp-ext=%01%00%00%00` | `zsh extdisp-enable/verify.sh` | `sudo nvram -d …:xegfx-disp-ext`, or unplug HDMI and reboot |
| 1b | (if 1 works) make it permanent; later try level 2 (USB-C DP) in a separate boot | this audit | `apply_config.py … extdisp1` (or `extdisp2`) | same | `… --off` |
| 2 | Battery temperature, SSDT-HPBATS v2 (P3, lowest risk) | this audit | copy `battery-sensors/SSDT-HPBATS.aml` to both `ACPI/`; `apply_config.py … battery` | `zsh battery-sensors/verify.sh` | `apply_config.py … battery --off` |
| 3 | EC OBF A/B (P2, diagnostic; fan RPM missing that boot) | this audit | `apply_config.py … ecfan-ab`; then ≥ 8 h of normal use | `zsh ec-obf-ab/verify.sh` | `apply_config.py … ecfan-ab --off` (do this whatever the result, unless you choose to keep the fan reader off) |
| 4 | C3 LPSS UART0/GSPI0 D3 (idle power) | acpi-opt | `bash ~/hackintosh/usb/acpi-opt-20261215/install.sh C3` | `bash …/verify.sh --idle` | `rollback.sh <backup>` |
| 5 | C4 NVMe ASPM L1 (idle power; boot disk, medium risk) | acpi-opt | `install.sh C4` | verify.sh; no IONVMe timeouts for a day | `rollback.sh` |
| 6 | X1 Ice Lake Cpuid1Data (biggest idle lever; touches XCPM P-states) | acpi-opt + CPU work | `install.sh X1`, alone, after checking with the CPU-frequency owner | `sysctl machdep.cpu.signature` = 460517; PC6/PC10 > 0 at idle; re-run the CPU load test (`run_load.sh`) | `rollback.sh` |
| 7+ | S1 (`-s0ixl12 -s0ixclkpm`), C5 (LAN ASPM), S2-S5 | acpi-opt | `install.sh S1` etc. | `s0ix-status.sh` after ≥ 10 min lid sleep | `rollback.sh` |

Why this order: boot 0 is already queued by another agent. External display is the most visible gap, and you can undo it
without touching the EFI. Battery and EC are low risk and independent. The idle-power steps go last, from least to
most invasive. X1 changes CPU behaviour that other workstreams tuned, so it goes in alone.

User-only actions (no build needed): sign in to an Apple Account (iMessage, FaceTime, App Store, Find My, Handoff);
set up Time Machine; turn on Siri if wanted; test the headphone jack (does the output switch when plugged in?) and the
HP Fn keys (mic mute, airplane mode). Hold off on FileVault: it needs `AppleSmcIo=true` first and makes Recovery-based
Aux KC repairs harder.


## !! DO NOT USE extdisp-enable ON CORE 743c6aac (12-15)
The installed core truncates intel_crtc_for_pipe() to 32 bits (implicit declaration) -> setting xegfx-disp-ext would very likely panic at boot. Use the hdmi-audio core 125f745d (usb/hdmi-audio-20261215) which fixes it.
