# IntelHybridCores 0.5.4 "fgpick": stop E / LP-E cores taking a foreground thread from a P core on its way

Status: **staged, nothing installed.** One kext change for OCXE only, `223863a3`. It replaces 0.5.3 fgup (`956f95d3`). No boot-arg or config change.

## 1. Cause (from XNU source, consistent with measurements)

Sources: `~/hackintosh/downloads/xnu-sched-20261215` (`sched_prim.c`, `sched_dualq.c`).

1. Something takes the thread off its P core: a preemption, a quantum end with an equal-priority thread queued, or the fgup kick. `thread_dispatch` then calls `thread_setrun`.
2. `choose_processor_smt` with IHC's foreground masks picks an idle P core X. `processor_setrun` puts the thread on the **shared** pset run queue (dualq, flat CTR: one pset). It then signals X: `sched_ipi_action` sets X to `PROCESSOR_DISPATCHING` and sends an IPI. X must first leave its C-state.
3. While X wakes, any other core that runs `thread_select` takes the queue head. Two cases:
   - An idle E or LP-E core woken by an unrelated interrupt. In `processor_idle`, `if (!SCHED(processor_queue_empty)(processor)) break;` sends it to `thread_select`.
   - An E core whose own thread just blocked or reached its quantum end.

   X then finds the queue empty and goes back to idle. XNU's own comment in `thread_dispatch` describes this: "it may just be stolen back by the idle core we just forced it off".
4. 0.5.3 fgup then preempts the thread at the E core's next context-switch check, about one quantum later. That costs a second migration.

A "kick an idle P" path is not needed. Every enqueue already signals an idle P (step 2). A P core that becomes idle checks the shared queue before it idles. The loss comes from the race, not from a missing kick.

## 2. Evidence (measured 12-19 22:20-22:27 with 0.5.3 installed, `evidence/`)

`tools/stb` is the 0.5.3 tool plus `STB_TR=1`. With it, stb logs every core change with its off-CPU gap, and samples idle P cores once per second with `host_processor_info`. Needs no root.

| run | P | E | LP | lost | throughput | E/LP stints per 20 s |
|---|---|---|---|---|---|---|
| imul 20 s, 200 µs chunks (`tr_full.txt`) | 90.9 % | 5.7 % | 1.7 % | 1.7 % | 93.8 % | 158 + 50 |
| imul 20 s (`tr_imul20_c200.txt`) | 93.6 % | 3.8 % | 1.1 % | 1.5 % | 95.9 % | 87 + 33 |
| zlib 15 s, 1 ms chunks (`tr_zlib15.txt`) | 96.8 % | 1.3 % | 0.1 % | 1.9 % | 96.9 % | 20 + 3 per 15 s |
| caller's run, 22:2x, busier system | 84.2 % | 8.5 % | 1.1 % | 6.2 % | 88.3 % | 187 + 34 |

What the measurements show:

- **Where the thread lands after leaving a P core.** In `tr_full.txt` the thread leaves a P core 658 times. 458 of those go to another P core, 156 to E and 44 to LP. So about 30 % of re-queues land on E or LP-E.
- **P cores are idle meanwhile.** On average 3.7 of the 6 P cores are idle each second (minimum 3.1).
- **The pickup is fast.** P to E has a mean gap of 0.37 ms, and 134 of 156 are under 0.5 ms. P to P has a mean gap of 0.29 ms. So the E core takes the thread within the same sub-millisecond window that an idle P core needs to wake. That is the race in step 3, not a long wait.
- **E stints end after about one quantum.** E stints average 7.6 ms (max 30) and LP stints 7.4 ms: that is the 0.5.3 fgup kick. Each round trip costs two migrations: E to P has a mean gap of 0.30 ms, plus a cold cache.
- **What "lost" is made of.** The split chunk of each migration and same-core stalls make up "lost": 263 stalls, 161 ms, from preemption or interrupts on the same core. The share of lost time and of E time grows with system load: 6.2 % lost in the caller's run on a busier system.
- **Not visible from user space.** Without root (no kdebug, no dtrace), stb cannot see whether the E core was idle-woken or running, or that X was DISPATCHING. 0.5.4 adds kernel counters that measure exactly this after boot (section 5).

## 3. Fix (0.5.4)

The fix is in the existing `sched_dualq_choose_thread` hook (`ctHook`). It adds no new hook, timer, IPI, cross-CPU call or MSR access. It runs under the pset lock that `thread_select` already holds.

An E or LP-E core returns "nothing to run" when all of these hold:

- mode is 2 or higher;
- the core has no bound threads;
- the shared queue holds **exactly one** thread;
- that thread is foreground class (QoS unspecified, legacy, user-initiated or user-interactive);
- some **P core is DISPATCHING**, i.e. the kernel signalled it out of idle, and that P core has no bound work.

How the E core then gets out of `thread_select`:

- **E core idle (woken by an unrelated interrupt):** it sets `must_idle`, which is strict mode's existing exit, and goes back to idle.
- **E core running, one pset:** it returns plain NULL. `steal_thread` is off with one pset (`sched_steal_thread_enabled` requires more than one pset), so `thread_select` keeps a current thread that can continue, or goes idle.
- **Running core with multiple psets:** it does not refuse, to avoid the steal-loop spin.

Why nothing starves:

- A DISPATCHING processor came from idle and always reaches `thread_select`, where it takes the queue head. The kernel itself already relies on this for the thread it queued.
- The rule applies only while that P core is still on its way. Once the P core leaves DISPATCHING, the same E core takes the thread as before.
- The rule requires that no other thread is queued, so no other thread loses its signalled core.
- Worst case: the P core takes an RT thread first. The foreground thread then waits until the RT thread blocks, or until the next scheduling event on any core, at most about one E quantum. That is the same exposure stock XNU has.

`sysctl debug.hc_fgpick` (root, default 1): 0 gives exact 0.5.3 behaviour, and the counters keep counting. `debug.hc_fgup` is unchanged.

`debug.hc_stat` gets ` | fgpick 1 left N (E idle A busy B) other C`:

- **left:** how many times the thread was left to the P core.
- **A / B:** the E or LP-E core was idle-woken / running. With fgpick=0, A and B count how often 0.5.3 lost the race, i.e. the attribution of each path.
- **other:** E or LP-E took a foreground head with no P core coming, or with more than one thread queued. Normal when every P core is busy.
- ` multi-pset` appears if the topology has more than one pset.

Build: `DEPS=$PWD/deps bash build-repro.sh <out>` in `~/hackintosh/src/cpu-perf-054/IntelHybridCores`.

- Built twice with byte-identical results: `223863a3…`.
- The same toolchain rebuilds 0.5.3 byte-exact (`956f95d3`).
- `nm -u` imports are identical to 0.5.3, 338 symbols.

`src/ihc-0.5.4-fgpick.patch` is against 0.5.3.

## 4. Expected vs proven

- **Proven:**
  - The mechanism, read from source.
  - E and LP-E pickups at sub-ms gaps while 3-4 P cores are idle, and about one-quantum E stints, measured.
  - A reproducible build with unchanged imports.
  - install.sh and rollback.sh, tested on a fake EFI.
- **Expected, not proven until booted:**
  - Most of the 120-210 E/LP stints per 20 s go away. The remaining ones are cases with no P core coming or with more than one thread queued; those are still corrected by fgup.
  - stb imul: P share of 95 % or more, throughput of 95 % or more on a busy system.
  - Lost time drops by about the split-chunk and cold-cache cost of the avoided migrations.
  - A small Geekbench 6 single-core gain over 0.5.3, because the remaining gap is mostly the clock (cause B in ../README.md).
- **Unknown:** what share of pickups are idle-woken E cores vs running E cores, and how often the queue holds more than one thread. The new counters answer both.

## 5. Install (user, one change, OCXE only)

```
bash ~/hackintosh/usb/cpu-perf-20261219/v054/install.sh   # expects 956f95d3; backs up kext + config to ~/hackintosh/backups; ocvalidate
# reboot -> OCXE
```

## 6. Verify after boot

```
sysctl debug.hc_log | grep "0.5.4 cpu-perf fgpick"
sysctl debug.hc_fgpick debug.hc_fgup                     # 1 1
cd ~/hackintosh/usb/cpu-perf-20261219/v054
sudo sysctl debug.hc_stat=0; STB_TR=1 tools/stb place imul 20 def 200; sysctl debug.hc_stat
# A/B and path attribution without reboot:
sudo sysctl debug.hc_fgpick=0; sudo sysctl debug.hc_stat=0; STB_TR=1 tools/stb place imul 20 def 200; sysctl debug.hc_stat
sudo sysctl debug.hc_fgpick=1
```

Pass criteria:

- With fgpick=1, the number of E/LP stints is well below that with fgpick=0.
- P share is 95 % or more.
- hc_stat `left` grows.
- No hangs or stutter in normal use.
- hc_stat does not show ` multi-pset`.

## 7. Rollback

- Runtime: `sudo sysctl debug.hc_fgpick=0` gives exact 0.5.3 behaviour.
- Files: `bash ~/hackintosh/usb/cpu-perf-20261219/v054/rollback.sh` restores the backed-up 0.5.3 (`956f95d3`).
- Any time: boot the OC profile, which is unchanged.

## Files

- `kext/IntelHybridCores.kext`: 0.5.4, `223863a3`.
- `src/`: the patch against 0.5.3, the full .cpp and Info.plist.
- `tools/stb(.c)`: stb with `STB_TR=1` transition stats.
- `evidence/`: the raw runs.
- `SHA256SUMS`.
