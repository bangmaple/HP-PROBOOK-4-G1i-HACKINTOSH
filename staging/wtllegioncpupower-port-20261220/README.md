# WTLLegionCpuPower review 2026-12-20 (nothing ported)

Result: NOTHING TAKEN. No kext built, nothing to install, no rollback needed. Verdicts in verdicts.tsv (19 rows, all 13 commits of the only branch).

## What the repo is
github.com/watchthelight-labs/WTLLegionCpuPower (renamed from LegionCpuPower), one branch (main, 7a075fe, 0.4.2, 2026-11-26), cloned untrusted to ~/hackintosh/downloads/wtl-20261220/repo (scripts not run). Single Lilu plugin src/LegionCpuPower.cpp (597 lines) for Core Ultra 9 275HX on a Lenovo Legion 5 15IAX10, plus Lenovo-only fan control (GZFD WMI) and a LegionFan menu bar app. It is a separate, independent lineage; not related to ThinkBookHWPFix/IntelHybridCores/CpuTopologyRebuild.
Its four ideas: (1) copy MSR 0x610 PL1/PL2 into MCHBAR+0x59A0 (fixes firmware leaving 30 W there), (2) per-core HWP request using each core's own 0x771 lowest/highest (fixes XCPM max=54 being read in 61/70 MHz units), (3) static scheduler masks (pset +0x8a0 preferred = favoured P, +0x8a8 migration = E-cores), (4) heat guard lowering PL after 1 min at 100 C.

## Mapping to our stack (all four already covered or rejected)
1. MCHBAR PL: HWPFix 1.2.3 (1.1.4+ MMIO/MCHBAR 0x59A0, msr_pl*/mmio_pl*, pl3, dc_pl4) - covered, with lock check and fallbacks. Our PL is 1024 W anyway.
2. HWP units: HWPFix clears _xcpm_hwp_enabled and writes min/max = per-core HWP caps, desired 0, bit42 clear from the hook - covered, without cross-CPU calls.
3. Scheduler: IntelHybridCores 0.5.4 hooks choose_processor_smt (same 0x8a0/0x8a8 offsets, signature-resolved) with QoS-aware masks - superset. WTL's static always-avoid-E policy would hurt background QoS and spill-over; not ported.
4. Heat guard: skipped (guard, not root cause; machine limit is fused turbo bins + thermal; lowering PL would reduce, not raise, clocks).
Fan/Lenovo bits: skipped (no GZFD on HP).

## Notable negative finding
0.4.2 still calls mp_rendezvous_no_intrs every 60 s with hwp=1; the author documents two machines (Legion + XeGfx, ThinkBook 16 G7+ 225H) panicking with mp_kdp_enter timeouts. Same class as our earlier panic; confirms keeping our lazy per-core design. Our one remaining rendezvous is the single boot-time capability probe at patcher load in HWPFix (line ~2387 of src/hwpfix-122-pebias/ThinkBookHWPFix.cpp); not touched here, no panic reported from it at boot.

## Impact on open items
- Battery audio DSP starvation / P-core 4.45 GHz: WTL offers no new lever (its Legion result is also thermally limited at 100-104 C).

## Provenance
repo HEAD 7a075fedd717e04204f0c72a97f162f5e659322d; src/LegionCpuPower.cpp sha256 3b1fdfb41327c12ba74e8b30475402e0db93087aca085a72d0e9e86d15ca7d33.
Proven: source read and mapped to our code. Untested: nothing built or run (no change to test).
Install/rollback: none (no artifacts; install.sh/rollback.sh and SHA256SUMS intentionally omitted).
