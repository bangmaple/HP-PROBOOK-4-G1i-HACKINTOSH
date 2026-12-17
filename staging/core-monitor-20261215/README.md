# CoreMonitor 1.0.2 - menu-bar per-core monitor (HP ProBook 4 G1i, Core Ultra 7 255H)

Menu-bar app: one tiny bar per logical CPU (grouped P | E | LP-E) plus total %, and a popover with
per-core utilization, per-core effective MHz, per-cluster avg/max MHz, package/cores/GPU power,
package/hottest-core temperature and active CPU limit reasons. Light/dark follows the system
(template status image, SwiftUI semantic colors). Refresh 1 s.

Built with Command Line Tools only (clang + swiftc + ad-hoc codesign). No kext change needed.

## Changes
- 1.0.2: popover layout. (a) First open was cut: 1.0 created the SwiftUI view lazily on click and NSPopover was
  shown before the view had a size. Now the view is created once at launch (it only gets new data while open), the
  first sample is taken at launch, and `popover.contentSize` is set from SwiftUI's `sizeThatFits` for the exact
  width BEFORE `show`. (b) Content shifted left / clipped: a row wider than the 336-pt inner width widened the
  VStack, which SwiftUI centred inside the 360-pt frame, pushing everything past the left edge. Now the content is
  clamped to the inner width and pinned leading (380 pt popover, 16 pt left/right padding), summary texts shrink to
  fit (`minimumScaleFactor`) instead of overflowing, the picker sizes itself, the footer text wraps. (c) Short
  screens: height is capped to the visible screen height and the core list scrolls (header/footer stay).
  Verified with `--render` (real AppKit rendering of the hosting view at the exact popover size, margins measured
  from the pixels: left 16 pt / right 16-17 pt, light and dark) and `--fit` (380 x 569 pt here; on a 430-pt
  screen 380 x 400 with a 169-pt scrolling core list).
- 1.0: first version.

## Data sources (all read-only, no root)
| what | source | status |
|---|---|---|
| per-core utilization | `host_processor_info(PROCESSOR_CPU_LOAD_INFO)` tick deltas (user+sys+nice) | proven |
| per-core frequency | IOReport group `pmtelemetry_cpu`, channels `MSR_IA32_ACNT n` / `MSR_IA32_MCNT n` (= APERF/MPERF per CPU). MHz = dACNT/dMCNT x TSC (`machdep.tsc.frequency`, 3686.4 MHz) = average clock **while in C0** | proven: idle E-cores ~400 MHz, all-core `yes` x16 load: P 3973 / E 3586 / LP-E 1732 MHz |
| C0 residency (dump only) | dMCNT / (dt x TSC) | proven, tracks utilization within ~1-2 % |
| package / IA cores / GT power | same IOReport group, `MSR_IA32_PKG/PP0/PP1_ENERGY_STATUS` deltas, unit from `MSR_IA32_PKG_POWER_SKU_UNIT`; SMC `PCPT/PCPC/PCPG` fallback | proven (agrees with SMC PCPT within ~1 W) |
| temperatures | VirtualSMC/SMCProcessor via AppleSMC: `TC0P` (package), max of `TC1C..TC8C` (cores) | values as SMCProcessor reports them |
| limit reasons | IOReport `msr limits` subgroup ("CPU LIMIT ..." counters > 0 in the interval) | proven |

Note: IOReport `pmtelemetry_cpu` is Apple's own code; each sample collects the per-CPU MSRs with one
`mp_cpus_call` in the kernel (same mechanism `powermetrics` uses). That is NOT ThinkBookHWPFix and
NOT `debug.arlhwp`. The app samples it once per second only.

If `pmtelemetry_cpu` is missing, the app shows utilization only and frequency "n/a".

## How core types were mapped (evidence)
1. Primary: `sysctl debug.hphwp.status` (ThinkBookHWPFix 1.1.8, read once at app start). Its
   `CPUnn[P |E |LP apic=..]` lines come from CPUID 0x1A (core type 0x40 = Core, 0x20 = Atom; native
   model 0x2 = LP-E) executed on each CPU at boot, indexed by xnu `cpu_number()` - the same index
   `host_processor_info` and IOReport use. The 1.1.8 status handler does no rendezvous (reads cached
   per-core values + package MSRs on the calling CPU). `debug.arlhwp.*` is never read.
2. Fallback (no HWPFix): 32 short user threads run CPUID 0x1F (x2APIC id) + 0x1A; xnu numbers
   logical CPUs in ascending APIC-id order, so sorted APIC ids give cpu_number -> type.
   Checked with `CM_NO_HWPFIX=1`: identical map.
3. Last fallback: built-in 255H layout.

Result on this machine (both methods agree):
- P-cores (Lion Cove): CPU 0, 1, 10, 11, 12, 13 (APIC 0, 8, 32, 40, 48, 56; HWP highest 82)
- E-cores (Skymont, compute tile): CPU 2-9 (APIC 16-30; HWP highest 62)
- LP E-cores (Crestmont, SoC tile): CPU 14, 15 (APIC 64, 66; HWP highest 25). Arrow Lake-H's LP-E
  cores are Crestmont (Meteor Lake SoC tile), not Skymont.
`hw.perflevel*` is useless here (`hw.nperflevels: 1`, "Standard"); `hw.physicalcpu` reports 8.

Why no HWPFix 1.1.9: the IOReport path already gives per-CPU APERF/MPERF without root, so the
optional `debug.hphwp.corefreq` kext addition was not built (no kext change = no boot risk).

## Overhead
Measured with `ps -o utime,stime` over 30 s, menu closed: ~0.15-0.2 s user + ~0.1 s system per
30 s = about 0.8-0.9 % of one core (system part is the IOReport MSR collection). The SwiftUI
popover view is created once and only receives new data while open (1.0.2 re-measured: ~0.9 %). RSS ~110 MB (AppKit/SwiftUI + the Xe Metal bundle the
system loads into every GUI app).

## Files
- `CoreMonitor.app` - the app (ad-hoc signed, x86_64, macOS 13+)
- `src/main.swift` (UI, sampler, `--dump`, `--render`), `src/cm_native.c/.h` (IOReport, ticks, SMC,
  core-type map), `src/Info.plist` (LSUIElement = menu-bar only)
- `build.sh` - reproducible build (built twice to different dirs: identical sha256)
- `dump-sample.txt` - one `--dump` sample from this machine
- `SHA256SUMS`

## Install (user)
```
cp -R ~/hackintosh/usb/core-monitor-20261215/CoreMonitor.app /Applications/
open /Applications/CoreMonitor.app
```
First run: it is ad-hoc signed and not quarantined (built locally), so it opens directly. If
Gatekeeper complains (e.g. after copying through AirDrop), right-click > Open once. No
permissions prompts are needed. "Launch at login" in the popover uses SMAppService; macOS may
ask you to approve it in System Settings > General > Login Items. Menu-bar style picker:
Bars + %, Bars, %, or "P x.x E x.x" GHz.

CLI:
- `CoreMonitor.app/Contents/MacOS/CoreMonitor --dump` - one 1 s sample as text
- `... --render out.png [dark]` - draws the real popover view at its exact popover size into a PNG and prints
  the measured left/right content margins
- `... --fit` - prints the popover size the first click will use (and the capped size for a short screen)

## Verification
`--dump` under idle and under 16 x `yes` (see numbers above); GUI launched from the staging dir for
6-40 s, status item present, quit by PID. Popover rendered light + dark via `--render`.

## Rollback
Quit from the popover (Quit), untick "Launch at login" first if enabled, delete
`/Applications/CoreMonitor.app`. Preferences: `defaults delete local.hp.CoreMonitor`.
Nothing else on the system is changed.

## Proven vs speculative
- Proven: core map, utilization, per-core effective MHz, power, limits (numbers above).
- Speculative / caveats: frequency of an almost idle core (grey in the UI, C0 < 1 %) is an
  average over very few cycles and jumps around; `TC0P` is whatever SMCProcessor publishes (it read
  80-102 C while HWPFix's MSR 0x1B1 readout said ~78 C earlier - not cross-validated); the meaning of
  `TC1C..TC8C` per physical core is SMCProcessor's numbering (8 keys for 16 cores), only the max is shown.
