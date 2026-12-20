# CPU benchmark gap on the HP ProBook 4 G1i (Core Ultra 7 255H): causes and the staged fix

Status: **staged, nothing installed.** There is one kext change, IntelHybridCores 0.5.3 "fgup", for OCXE only. It needs no boot-arg and no config change.

Baseline (12-19, AC): Geekbench 6.7.1 scored 1979 single-core and 11835 multi-core. Published 255H results are about 2750 / 15000 on Windows and 2247 / 10522 on Linux. Cinebench 2026 1T scored 394.

## 1. Root causes of the single-core gap, measured today

### A. Foreground threads run on E and LP-E cores for hundreds of ms while P cores sit idle (proven, the main cause)

Tool: `tools/stb place <kernel> <sec>`. One default-QoS thread runs the kernel in 1 ms chunks. Before and after each chunk it reads CPUID 0xB, the x2APIC id of the core it is running on. RDPID and TSC_AUX are always 0 on this XNU, so they cannot be used.

| Run (evidence/) | P | E | LP-E | lost | throughput vs. staying on the best P core |
|---|---|---|---|---|---|
| imul 20 s | 51.7 % | 33.7 % | 9.6 % | 5.0 % | 74.7 % |
| imul 8 s (`p1.txt`) | 58.6 % | 26.0 % | 11.3 % | 4.0 % | 77.5 % |
| zlib deflate 15 s | 79.8 % | 11.1 % | 7.1 % | 2.0 % | 87.2 % |
| imul 15 s (`tl.txt`) | 73.9 % | 17.1 % | 7.6 % | 1.4 % | 86.8 % |

- Relative speed per class, measured: E runs zlib at 79 % of P and LP-E at 42 %. For 64-bit IMUL the figures are 65 % and 26-29 %.
- There are 33 migrations per second.
- Stint lengths:
  - E: mean 74-113 ms, max 560 ms.
  - LP-E: mean 181-192 ms, max 436 ms.
  - P: mean 417-450 ms.
- `evidence/tl.txt` together with `cl.txt` gives a per-second timeline next to per-CPU load. Two examples:
  - t=14: the thread spent 433 ms on LP-E cpu14 while P cores 0/1/10-13 were 37/12/8/6/8/5 % busy.
  - t=2: it spent 603 ms on E cpu4 while the P cores were 6-29 % busy.

Mechanism, from XNU source (`~/hackintosh/downloads/xnu-sched-20261215`) and the IHC source:
1. IHC mode 2 steers a thread only when it wakes, through the `choose_processor_smt` preferred and migration masks.
2. dualq has one shared main run queue per pset, and with CTR flat mode there is one pset. Whichever CPU runs `thread_select` first takes a waiting thread. That includes an E or LP-E core finishing a short task, which explains why the thread lands on LP-E while compute E cores are idle: `choose_processor` itself would pick E before LP.
3. Once a foreground thread runs on E or LP-E, nothing moves it back. IHC's `thread_avoid_processor` hook only moves *background* threads off P. So the thread stays until it is preempted or blocks.

### B. The busy P core runs at about 4.4-4.5 GHz, not 5.1 GHz (measured; caused by the platform and the load, not by HWP)

- Under 1T load, `cpufreq -t 1` gives a P median of 4442 MHz and a max of 5089 MHz.
- `--ior` reports `lim=THERMAL,ICCMAX/PL4/OTHER,MAX_TURBO_LIMIT` in every sample.
- The package draws 35-38 W with one stb thread plus the background load. TC0P is 89-96 °C. The fan was at 3781 of 4556 rpm, not at max.
- MAX_TURBO_LIMIT is the turbo-ratio-by-active-cores limit. The background load keeps 4-6 cores in C0: RustDesk at 84-134 % CPU, WindowServer at 27 %, Chrome, and GT at 5 W. `c0any` is 100 % and the P cores are 40-60 % C0. So a single thread gets the multi-core turbo bin, not 5.1 GHz.
- AVX2 offset: none measurable. An FMA loop and an IMUL loop gave the same cluster clocks, within noise (`ior_imul.txt`, `ior_fma.txt`).
- HWP is fine:
  - `debug.hphwp.status` shows EPP 0x00 on every core on AC.
  - Desired is zeroed (autonomous), max is 255, all P cores have highest=82, and there is no favored-core skew.
  - pebias only acts on battery.
  - Nothing to change in HWPFix.

### C. Memory is not a cause (measured)

- The machine has 2 x DDR5-5600 SODIMMs (Micron + Samsung) on two controllers, i.e. dual channel, 89.6 GB/s theoretical.
- Bandwidth: 14 threads reach 73 GB/s copy and 65.6 GB/s read, which is normal at about 80 % of theoretical. 1 thread reaches 25.7 GB/s triad.
- Latency: L1 0.83 ns, L2 about 4-6 ns, L3 19-28 ns. DRAM is 127-139 ns at 32-256 MiB with 4 KiB pages, which is typical for Arrow Lake.
- Many published 255H results use LPDDR5X-8400, which gives a small multi-core advantage. That is hardware, not a fault.
- The Ice Lake CPUID spoof (Cpuid1Data, signature 0x706E5) keeps AVX2/VAES/SHA/GFNI. Geekbench took its AVX2 path.

## 2. Multi-core gap (explained, mostly not fixable in software)

- 16T is sustained at about 31-35 W, limited by THERMAL and MAX_TURBO. Clocks are P 4.09, E 3.69 and LP 1.60 GHz.
- The package is at 89-96 °C with the fan not at max.
- RustDesk alone takes about 1-1.3 cores of about 11 effective cores, roughly 8-10 %.
- Windows results near 15000 come from higher-power chassis and/or LPDDR5X-8400. The Linux 255H run scored 10522, below ours.
- The fgup change also helps multi-core slightly: threads that start on LP-E move to compute E (speculative, not measured).

## 3. What each factor costs on single-core (estimates from the measurements above)

| Factor | Loss | Basis |
|---|---|---|
| Foreground on E/LP-E (A) | 13-25 % | stb throughput 75-87 % of all-on-P, plus cache-cold migrations |
| P clock 4.45 vs 5.1 GHz (B) | about 10 % | GB6 scales below linearly with clock. Platform thermal and background C0 cause it |
| Background CPU (RustDesk and others) | a few % | It takes P cores, adds heat, and raises the active-core count |

0.8 x 0.9 x about 0.97 ≈ 0.70. 1979 / 0.70 ≈ 2800, which matches the Windows figure. The macOS-vs-Windows Geekbench difference itself is not measured. No same-machine Boot Camp comparison was found.

## 4. The fix: IntelHybridCores 0.5.3 "fgup" (root cause of A)

`src/ihc-0.5.3-fgup.patch` against the installed 0.5.2 (`~/hackintosh/src/kext-audit/IntelHybridCores`). The patched tree is `~/hackintosh/src/cpu-perf/IntelHybridCores`.

- The existing `sched_dualq_thread_avoid_processor` hook now also handles a foreground-class thread (QoS unspecified, legacy, user-initiated or user-interactive in mode ≥ 2; never real-time; never a thread bound to that CPU) that is running on an E or LP-E core.
  - It returns "avoid" when a P core (P primaries on HT CPUs) is idle.
  - On LP-E it also returns "avoid" when a compute E core is idle.
- XNU then preempts the thread at its next context-switch check, which runs at every quantum and AST. `choose_processor` with IHC's foreground masks then picks the idle P core.
- So a misplaced foreground thread is now corrected within one quantum (about 10 ms), not 100-500 ms.
- It uses no new hook, no timer, no cross-CPU call and no MSR access. It reads the same processor state fields the existing background path reads.
- `sysctl debug.hc_fgup` (root, default 1) turns it off at runtime. `debug.hc_stat` shows ` | fgup 1 moved N`.
- Build: `DEPS=deps bash build-repro.sh`, built twice with the same result, sha `956f95d3…`.
  - Imports are identical to the installed 0.5.2.
  - An unmodified 0.5.2 rebuild has the same `__TEXT` as the installed `7615ec9d`; only LC_UUID and the ad-hoc signature differ.
  - The `deps/MacKernelSDK` symlink now points to `src/btleadv-enhanced/deps/MacKernelSDK`. The old target's `Library/x86_64` is empty.
- Not done, on purpose: refusing foreground threads in E's `choose_thread`. That would also stop the initial pickup, but it can leave a thread waiting if no P core gets signalled. Upmigration alone limits the damage to one quantum.

Expected gain (speculative until booted): +10-25 % single-core CPU-bound throughput, i.e. GB6 SC about 2200-2450. Multi-core: small. Cinebench 1T: similar to GB SC.

## 5. Install (user, one change, OCXE only)

```
bash ~/hackintosh/usb/cpu-perf-20261219/install.sh     # backs up the kext + config to ~/hackintosh/backups, copies 956f95d3, runs ocvalidate
# reboot -> OCXE
```
The script was tested on a fake EFI copy, including rollback. Boot-args are unchanged (1010 bytes).

## 6. Verify after boot

```
sysctl debug.hc_log | grep "0.5.3 cpu-perf fgup"
sysctl debug.hc_fgup                                  # 1
sysctl debug.hc_stat                                  # "... | fgup 1 moved N", N grows under load
~/hackintosh/usb/cpu-perf-20261219/tools/stb place imul 20
~/hackintosh/usb/cpu-perf-20261219/tools/stb place zlib 15
```
- Pass: P share ≥ 95 %, E/LP stints at most a few ms (mean ≤ 15 ms), and "throughput vs all-on-best-P" ≥ 95 %.
- A/B without a reboot: `sudo sysctl debug.hc_fgup=0`, run stb again, then `=1`.
- Then run one GB6 run, ideally with no RustDesk session active.

## 7. Rollback

- Runtime: `sudo sysctl debug.hc_fgup=0`.
- Files: `bash ~/hackintosh/usb/cpu-perf-20261219/rollback.sh` restores the backed-up 0.5.2 (`7615ec9d`).
- Any time: boot the OC profile, which is unchanged.

## 8. Optional, not staged (the user decides)

- For benchmark runs, end the RustDesk session or close it, and set the fan to max (SMCHPSensors / HP WMI fan path, see HP-NOTES 12-16 21:0x). Both address cause B.
- No boot-arg, XCPM or `-cputsclock` change is proposed. Nothing measured points at timer or idle overhead: the loss is placement plus clock.

## 9. Proven vs speculative

- **Proven (measured or read from source):**
  - Single-thread placement (P share 52-80 %) and long E/LP stints while P cores are idle.
  - Per-class speed.
  - Clock limits (THERMAL, MAX_TURBO) at 89-96 °C.
  - HWP/EPP state is fine.
  - Memory config and bandwidth are normal.
  - The XNU and IHC mechanism, from source.
  - The kext builds reproducibly with unchanged imports.
- **Speculative:**
  - The fgup effect on a booted system and the GB6 gain.
  - The exact share of the clock loss that is thermal vs. turbo-ratio. MSR 0x1AD/0x1AE are not exposed by HWPFix, so the TRL table was not read.
  - The multi-core effect.

## Files

- `kext/IntelHybridCores.kext`: 0.5.3, `956f95d3`.
- `src/`: the patch and the patched .cpp.
- `tools/stb(.c)`:
  - `stb place <imul|fma|zlib|chase|stream> <sec> [def|ui|in|ut|bg]` (`STB_TL=1` adds a per-second timeline)
  - `stb lat`
  - `stb bw N`
- `evidence/`: raw outputs.
- `SHA256SUMS`.
