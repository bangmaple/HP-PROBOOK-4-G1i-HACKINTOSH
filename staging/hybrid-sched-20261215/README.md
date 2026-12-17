# Hybrid scheduling on the HP ProBook 4 G1i (Core Ultra 7 255H): why the E-cores sit idle and the staged fix

Status: **staged, nothing installed.** Three steps, one per boot, all in the OCXE trial profile. OC is not touched.

## 1. Measured (macOS 26.7.3 25G342, AC power, ctra2=unifypset, 2026-12-15)

Core map, from `sysctl debug.hphwp.status` (HWPFix 1.1.8, which reads CPUID 0x1A on each CPU) and the A2 `A2HwpDump` (MSR 0x771):

| CPU ids | Class | APIC | HWP highest | Max clock |
|---|---|---|---|---|
| 0, 1, 10-13 | P, Lion Cove | 0, 8, 32-56 | 82 | 5.1 GHz |
| 2-9 | E, Skymont (compute tile) | 16-30 | 62 | 4.4 GHz |
| 14, 15 | LP-E, Crestmont (SoC tile) | 64, 66 | 25 | 2.5 GHz |

HWPFix labels a CPU "LP" when its CPUID.1A native model id is 0x2, which is Crestmont in Linux `intel-family.h` (Skymont is 0x3). Every core currently has EPP 0x20.

Per-CPU busy %, from `tools/cpuload` (host_processor_info). Raw data is in `evidence/`.

| Case | P 0,1 | E 2-9 | P 10-13 | LP 14,15 |
|---|---|---|---|---|
| 3 min of normal use (avg) | 45 / 34 | 2-5 | 20-26 | 3 |
| + 2 spinners, normal | 75 / 59 | 1-6 | 48-64 | 4-5 |
| + 2 spinners, `nice 20` | 80 / 52 | 1-7 | 42-61 | 4-5 |
| + 2 spinners, `taskpolicy -b` (darwinbg, background QoS) | 70 / 55 | 0-5 | 41-56 | 2-3 |
| + 4 spinners, `taskpolicy -b` | 73 / 78 | 0-9 | 80-92 | 5 |
| + 6 spinners, normal | 95 / 95 | 11-25 | 97-98 | 9-13 |
| + 12 spinners, normal | 98 | 41-91 | 98 | 62 |

The E-cores and LP-E cores stay near 0 % until all 6 P-cores are close to full, and background QoS makes no difference. So the user's observation is confirmed.

## 2. Root cause (proven)

1. **XNU on x86 has no P/E concept.** The Edge/AMP policy, which sends background work to the E-cluster, is compiled only for arm64: `osfmk/kern/sched.h` defines `CONFIG_SCHED_EDGE` only under `__arm64__ && __AMP__`, and `sched_amp.c` is `#if __AMP__`. This Mac reports `kern.sched: dualq` and `hw.nperflevels: 1`. x86 creates one `CLUSTER_TYPE_SMP` pset per LLC (`osfmk/i386/cpu_topology.c`, `cpu_topology_start`). Source: apple-oss-distributions/xnu `main`, copy in `~/hackintosh/downloads/xnu-sched-20261215/`.
2. **The installed CpuTopologyRebuild A2 (`ctra2=unifypset`) makes every E and LP-E core an SMT secondary of a P-core.** Live `ioreg` shows: `PSET0 cpu=0xffff pri=0x3c03`, so only CPUs 0, 1, 10-13 are primaries. E-cores 2-9 hang under the P-cores, and LP 14/15 hang under P13/P12. XNU's SMT logic in `sched_prim.c` then keeps work off the secondaries:
   - `choose_processor_smt` takes any idle primary before any secondary.
   - In `thread_select`, a secondary goes idle while any primary is idle ("There are idle primaries", `idle_reason = 3`).
   - `sched_SMT_balance` IPIs running secondaries off when a primary pair goes idle.
   - Secondaries never steal work (`sched_dualq_steal_thread`).

   So E-cores only run work once all 6 P-cores are busy. That is the A2 author's intent: their measurement shows 1T work on a P-core 98 % of the time with unifypset vs 33 % with no CTR.
3. **Without A2 it is no better.** Native XNU on the 255H links all eight E-cores (c2-c9) as secondaries of c1, because APIC order is interleaved (P0, P1, E0..E7, P2..P5, LPE). This shows in `PSET_PRE` here and is documented by the A2 author. In native mode the LP-E cores are primaries in their own pset.
4. **Every A2 mode pairs E-cores on Arrow Lake.** `psetonly` and `perdie` pair them too, and on CPUs without HT A2 2.2.0 forces `g_smt_spoof = true` even when `ctrsmt=off` is set. The source is public: change-48/HONOR-MagicBook-Art-14-2025-Hackintosh `components/09-power-smc-sensors/a2-cputopologyrebuild`, commit a5f8ced. Its README lists the installed sha `94b31794…`. So **no boot-arg alone can fix this.**
5. **HWP/EPP is not the cause.** Every core runs EPP 0x20. The complaint is about where work lands, not frequency. A user-space "thread director" is not feasible: macOS x86 has no CPU-affinity API (`THREAD_AFFINITY_POLICY` is only an L2/LLC grouping hint, and with one LLC it does nothing), and `taskpolicy -b` only lowers priority and throttles I/O, as the table shows.

## 3. What is staged

### A. `kexts/CpuTopologyRebuild.kext`: A2 2.2.1 (sha `60acc39d…`)
- Built from the public A2 source with a 74-line patch, `src/a2-ctr/a2-2.2.1-flat.patch`.
- New behaviour is opt-in via `ctrsmt=off`, which is now honoured on CPUs without HT:
  - E-cores are not paired.
  - LP-E cores still join pset 0 (unifypset), but as primaries.
  - The post-sort reset also runs with 0 pairs, so XNU's native "E under c1" pairing is cleared.

  Expected result: all 16 CPUs are primaries in one pset (`pri=0xffff`), `flat=1` appears in `A2Status`, and `hw.physicalcpu` becomes 16.
- Without `ctrsmt=off` the code path is identical to 2.2.0. The `ctra2_hwp=auto` XCPM HWP patch is unchanged and independent of the mode.
- Build: CLT clang plus MacKernelSDK @429305c and Lilu 1.7.3 headers (`src/a2-ctr/build.sh`). The build is reproducible: two builds give the same sha. It cannot be byte-identical to the author's Xcode build. Instead, a rebuild of the unmodified source has the same strings and the same imports apart from SDK vtable-slot names, and the patched build has exactly the same imports as the unmodified rebuild.

### B. `kexts/IntelHybridCores.kext`: IntelHybridCores 0.5.1 plus an Arrow Lake LP-E patch (sha `e5835a8d…`)
- **Upstream** (rodgod-rr/IntelHybridCores, MIT, commit 6d2631b) is a Lilu plugin. It does the following:
  - Routes `choose_processor_smt`. Around the original call it fills the per-pset `perfcontrol_cpu_preferred/migration_bitmask` fields, which XNU already honours but only the ARM CLPC sets, from each thread's QoS.
  - In strict mode 4, it also routes the dualq `choose_thread` and `thread_avoid_processor`.
  - Shows `hw.nperflevels=2` and P/E labels in Activity Monitor.
  - Has an optional MMIO PL1 feature, off by default. It does **no HWP or EPP writes and no MSR writes**: only `rdmsr` in the PL1 info sysctl.
  - Modes (`hcmode`, default 2): background/maintenance work goes to E, everything else to P, and background work on a P-core moves to an idle E.
  - Upstream was tested on Alder Lake and Raptor Lake, on exactly this kernel (25G342). I checked statically that all of its table signatures (`choose_processor_smt` pref/mig/pri/prim, the dualq table, choose_thread, avoid) match `/System/Library/Kernels/kernel` on this machine.
  - It refuses to hook (state 6) if any E-core is an SMT secondary. **That is why step A is required first.**
- **What I added** (`src/ihc/ihc-0.5.1-arl-lpe.patch`, 170 lines): LP-E as a third class.
  - Detection: an Atom CPU is LP-E if it has **no L3** in CPUID leaf 4 while other Atom CPUs do. The fallback rule is the **minority CPUID.1A native model id**, which here is Crestmont 0x2 vs Skymont 0x3. Both results are logged.
  - Policy is set with `hclp=N` or the root-only sysctl `debug.hc_lp`:
    - 0: upstream behaviour.
    - 1 (**default when LP-E is found**): background work goes to compute E first, then LP-E, then P.
    - 2: LP-E first, then compute E, so the compute tile can idle. This is the intended use of Intel's low-power island; try it on battery.
  - Foreground work is unchanged: P first, then E. LP-E is avoided because it is limited to 2.5 GHz.
  - `debug.hc_stat` shows the `LP` mask and LP counters.
  - Alder/Raptor Lake, which have no LP-E, behave exactly as upstream.
  - No per-class EPP was added: HWP belongs to HWPFix, and two kexts writing 0x774 would fight.
- Build: `src/ihc/build-repro.sh` (upstream `build.sh` plus `-ffile-prefix-map`, no `-g`, `strip -S`). It is reproducible (`e5835a8d…` twice). Unmodified upstream built the same way gives `546513a8…`, with imports identical to the author's release zip. The release zip itself is not byte-reproducible because it is built with `-g` in a random temp dir.

### C. Tools
- `tools/cpuload`: per-CPU busy %, no root needed.
- `tools/loadtest.sh`: places N spinners under normal, nice, `taskpolicy -b` and `-c background`, then reports per-CPU load.
- `staged/verify.sh`: shows the live mode, A2Status, pset/primary map and IHC selftest/stat/log, then runs the load test. `--quick` skips the load test.
- `staged/install-hybrid.sh`: the installer (status / step1-3 / undo3-1). It backs up the config and kexts to `~/hackintosh/backups` and runs ocvalidate. It was tested on a fake EFI.

## 4. Install: one change per boot (user, with sudo)

```
cd ~/hackintosh/usb/hybrid-sched-20261215/staged
sudo bash install-hybrid.sh step1     # OCXE: CpuTopologyRebuild 2.2.1, no boot-arg change
#  reboot -> OCXE -> bash verify.sh --quick : VersionInfo A2-2.2.1-hwp-flat..., A2Status identical to now plus "flat=0", pri=0x3c03, hwp=auto:OK
sudo bash install-hybrid.sh step2     # OCXE boot-args += ctrsmt=off
#  reboot -> OCXE -> bash verify.sh : A2Status flat=1 pairs=0, PSET_POST pri=0xffff (1 pset); load test: E-cores used early (QoS-blind)
sudo bash install-hybrid.sh step3     # OCXE Kernel/Add += IntelHybridCores.kext right after CpuTopologyRebuild (Lilu stays first)
#  reboot -> OCXE -> bash verify.sh : hc_selftest "ok state 1", hc_log "LP E: 0xc000 ... hclp=1", hc_stat P 0x3c03 E 0xc3fc LP 0xc000
```

Exact OC edits, if you prefer to apply them by hand in OCXE (then run ocvalidate):
- Step 1: replace `EFI/OCXE/Kexts/CpuTopologyRebuild.kext` with `kexts/CpuTopologyRebuild.kext`. The config does not change.
- Step 2: `NVRAM/Add/7C436110-…/boot-args`: append ` ctrsmt=off`. `boot-args` is already in NVRAM/Delete.
- Step 3: copy `kexts/IntelHybridCores.kext` to `EFI/OCXE/Kexts/`, and add a Kernel/Add entry directly after `CpuTopologyRebuild.kext`: `{Arch x86_64, BundlePath IntelHybridCores.kext, ExecutablePath Contents/MacOS/IntelHybridCores, PlistPath Contents/Info.plist, MinKernel 25.0.0, MaxKernel 25.99.99, Enabled true}`.
- Optional, later, one at a time: `hclp=2` (LP-first for background), and `hcpower=4,2` (strict mode 4 on battery, mode 2 on AC; set at runtime with `sudo sysctl debug.hc_power=4,2`).
- Once all of this is good in OCXE, run `PROFILE=OC sudo bash install-hybrid.sh step1` and so on.

## 5. Expected effect
- **After step 2 alone:** XNU picks the lowest-numbered idle CPU (`lsb_first`), with a preference for the thread's last CPU. Light work spreads 0 → 1 → E2-9 → P10-13 → LP14-15. The E-cores get used, but blindly: foreground threads can land on E-cores while P10-13 sit idle. This step only proves the topology. The A2 author measured worse 1T placement without pairing, so don't stay on step 2.
- **After step 3:** placement follows QoS.
  - Background/maintenance work (Spotlight, Time Machine, photoanalysisd, `taskpolicy -b`) goes to compute E, then LP-E.
  - Foreground/user-initiated work goes to P, then spills to E.
  - Upstream's own numbers on a 13450HX in mode 2, with 8 background loops: P/E 794 %/147 % before, 522 %/388 % after. Mode 4 gives 95 %/400 %, with less package power but about 30 % lower work per joule.
  - There are no battery-life measurements for Arrow Lake-H anywhere (speculative). Re-run `tools/loadtest.sh`: the `taskpolicy -b` rows should move to CPUs 2-9 (and 14/15).

## 6. Rollback
- Any time: pick **OC** in the OpenCore picker. It is unchanged and still has 2.2.0 and unifypset.
- Per step: `sudo bash install-hybrid.sh undo3`, then `undo2`, then `undo1`. Or restore the backups it printed in `~/hackintosh/backups/`.
- At runtime, without a reboot: `sudo sysctl debug.hc_mode=0` turns IHC steering off.

## 7. Proven vs speculative
- **Proven here:**
  - The core map and LP = Crestmont.
  - The idle E-cores (measured).
  - The SMT-secondary topology (live ioreg).
  - The XNU code paths that idle secondaries (source).
  - A2's forced spoof on no-HT CPUs (source).
  - The IHC signatures match this kernel (static check).
  - Both kexts build reproducibly with unchanged imports.
- **Speculative, not booted:**
  - That A2 2.2.1 flat boots cleanly. It uses the existing `ctrsmt=off` branch of upstream CTR, untested on ARL-H by anyone.
  - That IHC hooks with state 1 on ARL-H.
  - The real power and battery effect.
  - Whether LP-first (hclp=2) lets the compute tile reach deeper idle. Package C-state residency is currently 0 for other reasons; see HP-NOTES 19:4x.
- **Boot-time risk:**
  - IHC does one `mp_rendezvous_no_intrs` running CPUID at Lilu patcher load. HWPFix 1.1.8 already does the same at boot on this machine, and the runtime-sysctl rendezvous that panicked was the old debug.arlhwp, which is a different case.
  - IHC's `debug.hc_mode/hc_power/hc_boost/...` sysctls are writable by any user (upstream design). My `debug.hc_lp` is root-only.
  - Never read `debug.arlhwp.*`. All checks here use `debug.hphwp.*`, `debug.hc_*` and ioreg.

## 8. Survey of other projects (web, 2026-12; see links)

| Project | Topology given to XNU | Result | Fits 6P+8E+2LPE? |
|---|---|---|---|
| b00t0x/CpuTopologyRebuild 2.0.2 | E-cores as SMT threads of P (default); `ctrsmt=off` gives real topology | ARL-H not supported (issues #24, #29: hang / APIC.aml needed) | no |
| A2 2.2.0-hwp (HONOR MagicBook Art 14, 255H), **installed** | E and LP-E paired under P (unifypset / perdie / psetonly all pair) | 1T on P 98 %, HWP unlock 3.09 → 5.0 GHz; no background offload | yes (same CPU) |
| rodgod-rr/IntelHybridCores 0.5.1 | real topology required; per-pset QoS masks plus dualq hooks | background moves to E (ADL/RPL); mode 4 halves background package power | partly: LP-E seen as E (fixed here) |
| blackrion/hackintosh-matebook14-tahoe (125H, MTL) | native plus IntelHybridCores `hcpower=4,4`; own HWP kext | author: cooler, foreground 9.6 % faster | similar (has LP-E) |
| watchthelight-labs/WTLLegionCpuPower (275HX) | static per-pset masks (P preferred / E avoided) | +10-13 % 1T | HX, no LP-E |
| ThinkBook 14 G7+ 225H/285H, MotoBook 60 Pro, Legion 5 275HX, Z890 EFIs | native or CTR default; ProvideCurrentCpuInfo, Cpuid1Data | no scheduling data | same family |

Nothing public shows E-cores as primaries with P-cores as secondaries, or separate psets per core type with measured results. No user-space steering tool exists.

Links:
- https://github.com/b00t0x/CpuTopologyRebuild
- https://github.com/b00t0x/CpuTopologyRebuild/wiki
- https://github.com/change-48/HONOR-MagicBook-Art-14-2025-Hackintosh
- https://github.com/rodgod-rr/IntelHybridCores (docs/DETAILS.md)
- https://github.com/blackrion/hackintosh-matebook14-tahoe
- https://github.com/watchthelight-labs/WTLLegionCpuPower
- https://github.com/SorasakiHinaHusband/ThinkBook-14-G7-IAH-225H-Hackintosh
- https://github.com/Fromnowon/ThinkBook-14-G7-IAH-Hackintosh
- https://github.com/sortedcord/MotoBook60Pro-Hackintosh-EFI
- https://github.com/7HE-W0R1D/Hackintosh-Z890M
- https://chriswayg.gitbook.io/opencore-visual-beginners-guide/advanced-topics/using-alder-lake ("macOS treats all cores the same")
- https://www.tonymacx86.com/goto/post?id=2293197
- LP-E background: https://www.intel.com/content/www/us/en/support/articles/000099551.html
- https://techpowerup.com/review/intel-meteor-lake-technical-deep-dive/3.html (LP-E on the SoC tile, outside the ring/L3, own L2)
- https://www.tomshardware.com/pc-components/cpus/intels-arrow-lake-h-could-feature-three-types-of-cpu-cores-according-to-linux-patch-hybrid-designs-could-get-more-complex
- Linux native IDs: https://github.com/torvalds/linux/blob/master/arch/x86/include/asm/intel-family.h (`INTEL_ATOM_CMT_NATIVE_ID 0x2`, `INTEL_ATOM_SKT_NATIVE_ID 0x3`)
- XNU: https://github.com/apple-oss-distributions/xnu (`osfmk/kern/sched_prim.c` `choose_processor_smt`/`thread_select`/`sched_SMT_balance`, `sched_dualq.c`, `sched.h`, `osfmk/i386/cpu_topology.c`)

## 9. sha256
See `SHA256SUMS`. CpuTopologyRebuild 2.2.1 `60acc39d6571b918f0ceab3ac9b59666e40db771b540054427897dd0137a0cca`; IntelHybridCores 0.5.1-ARL `e5835a8de7408655fbfc4493220f7f6a8246f3f7817a7a0a34d81e12e4669965`; installed A2 2.2.0 `94b3179481997071a58143420fb5194beebfd81bef1af17c53208b5f76edf6de`.
Sources: `src/` (patched sources, patches, build scripts). Full working trees: `~/hackintosh/src/hybrid-sched/{a2-ctr,ihc}`.
