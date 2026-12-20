# gpu-kernel-core18-20261219: the shmem page pool gives memory back (memory pressure, low watermark)

**2026-12-20: core18b (0.0.51, 03f3e350) = core18 + patch 66 (thread shadow table 4096 -> 65536 slots). `install-core18.sh install` now installs core18b. See the section "core18b" at the end.**

Status (2026-12-19): staged only, nothing installed. XeGfx **core18** = core17 e280bd2b + patch 65, version 0.0.50.
Reproducible: core17 rebuilt bit-for-bit first (gate e280bd2b, PASSED), then two identical core18 builds,
**4999b3b2f0b71bac9f6ac859fc40fb2095b13d067149767e0099f35604dca4c8** (the dev tree `tree18` gives the same hash).

## Root cause
- core17's pool (`fbsd/xg_vm.c`) had one way to give memory back: a thread call drains everything once the pool has
  seen no put or take for 1 s. That rule is all or nothing.
- On a live desktop the GPU frees and allocates every frame, so it never pauses for 1 s. The pool then stays at its
  cap: ~126 of 128 MB, wired. This was seen on hardware on 12-19 22:5x. At other times it holds less: 1456 pages at
  23:32, `measurements/core17-live-before.txt`.
- Nothing connected the pool to XNU's memory state. Wired pages cannot be compressed or paged out, so under memory
  pressure the system had to find that memory elsewhere.

## Fix (patch 65)
The pool's thread call is now a tick. It runs every 1 s, and only while the pool holds runs, as core17's call did.
Each tick asks `xg_vm_pool_keep()` (new `shim/include/xg_vm_pool.h`, pure code) how many pages to keep, then
gives the rest back to IOKit. It keeps the newest runs, at the list head where takes come from. The tail, which sat
unused the longest, goes back to IOKit.
1. **Memory pressure:** the tick reads `kern.memorystatus_vm_pressure_level`. That is the level Activity Monitor
   shows: 1 normal, 2 warn, 4 critical.
   - At warn or above the tick keeps nothing and starts a 30 s cooldown.
   - During the cooldown `xg_vm_pool_put` refuses freed runs, so they go back to IOKit straight away, as in core16c.
   - The first tick after the cooldown reads the level again.
2. **Low watermark:** `low` is the smallest pool size since the last tick. Takes lower it; puts do not raise it.
   - Those `low` pages sat in the pool for the whole second without being used, so they go back. The pool keeps
     the rest, which is the working set of that second.
   - An idle pool (no takes) has `low` = all of it, so it empties within 2 ticks. This replaces core17's idle rule.
   - A burst (newbo, 64 MB per iteration) cycles the pool near empty each second, so the pool is kept.
3. `debug.xegfx_shmem_pool_policy`: 1 = core18 (default), 0 = core17's rule (no pressure read, no trim).
   `debug.xegfx_shmem_pool=0` still turns the pool off.

### Why polling and not an event (KPI check on this machine, `kmutil libraries` on a probe kext)
- `kern.memorystatus_vm_pressure_level` through `sysctlbyname` (com.apple.kpi.libkern):
  - XeGfx already imports `sysctlbyname`, so the undefined symbols are unchanged.
  - macOS (`XNU_TARGET_OS_OSX`) has no privilege check on this read. `sysctl kern.memorystatus_vm_pressure_level`
    gives 1 here without sudo.
  - It is read at 1 Hz, only while the pool is not empty. The read is made from the thread call that already
    existed in core17, so no new timer was added.
- No kext KPI sends memorystatus level changes:
  - EVFILT_MEMORYSTATUS / NOTE_MEMORYSTATUS_PRESSURE knotes are per process.
  - `memorystatus_vm_pressure_level` itself and `vm_page_free_count` are not exported. `vm_page_wire_count` and
    `sane_size` are only in com.apple.kpi.private, which kpi_check forbids.
- Rejected: `mach_vm_pressure_monitor(TRUE, ...)` (com.apple.kpi.mach, xnu-12377 `osfmk/vm/vm_pageout.c:1117`).
  - It parks a thread on `&vm_page_free_wanted`. That event fires only when a thread is waiting for a free page,
    which is the emergency case.
  - It returns at once whenever `vm_page_free_count < vm_page_free_target`. That is macOS's normal state, because
    the file cache fills RAM, so the call would spin.
  - The parked thread cannot be woken to unload.
- Rejected: IOKit has no low-memory notification for kexts on macOS.

### Contexts (rules: nothing sleeps or allocates under a spinlock or with preemption off; no cross-CPU calls)
- Tick: runs as a thread call, so it can sleep.
  - It reads the sysctl **before** it takes the pool mutex. Checked in the binary: `callq _xg_vm_pressure_level`
    comes before `___mtx_lock_flags` in `_xg_vm_pool_drain`.
  - Under the pool mutex (MTX_DEF) it does only a list walk and arithmetic.
  - It frees runs after unlock, with core17's `xg_vm_run_destroy`, the same drain path as before.
- Put: one extra comparison under the existing pool mutex. Take: one extra min under the same mutex.
- No new kernel mappings and no new imports. Nothing new runs from a timer interrupt.

## Proven (offline, no kernel)
- `tools/poolsim.c` compiles the kernel's own `xg_vm_pool.h` and models put, take and tick
  (`measurements/poolsim.txt`; build-core18.sh runs it):
  - desktop (126 MB freed once, then 4 MB per frame of churn): core17 rule 126 MB after 10 s, core18 rule 4 MB
    after 3 s;
  - steady churn: the working set is not given back again and again;
  - 64 MB burst: 64 MB kept;
  - idle: 0 within 2 ticks;
  - warn: 0 at the next tick, puts refused for 30 s, pooling again after the cooldown;
  - critical: 0;
  - policy 0 ignores pressure (core17);
  - pool=0 empties it;
  - a failed level read (-1) counts as normal.
- Build (`measurements/build-core18.txt`):
  - gate core17 = e280bd2b;
  - core18 4999b3b2 twice;
  - undefined symbols identical to core17 (463);
  - link, kpi and shadow checks ok (5513 defined);
  - no rendezvous or mp_cpus_call imports;
  - compiler and link warnings identical to core17, apart from paths and line numbers;
  - CFBundleVersion 0.0.50;
  - `codesign -v` ok.
- `tools/pressure 256 1` ran: allocates, reads the level, releases.

## Expected (NOT proven: needs core18 loaded)
- Live desktop: the pool holds about the per-second working set (a few MB), not ~126 MB.
- newbo 64 MB: still served from the pool, as fast as core17 (~13 ms). The low watermark keeps the pool during a
  burst.
- Under real or simulated warn: `holds 0 pages`, `pressure ticks` > 0, `cooldown` > 0 ms, `puts refused` rising.
  After 30 s at normal level, pool hits again.
- There may be a small loss against core17 on workloads that pause between 1 and 2 s and then reallocate. Those
  pages now come from IOKit again, as on core16c.

## Counters and switches
- `debug.xegfx_shmem_t` gains the line
  `core18 pool policy P: returned N pages; pressure level L, pressure ticks K (M pages), cooldown C ms, puts refused in cooldown R`.
  The core17 pool line is unchanged. Its `drains` now counts ticks that returned pages.

| sysctl | core18 default | meaning |
|---|---|---|
| `debug.xegfx_shmem_pool_policy` | 1 | 1 = trim to the working set every 1 s and drop all at pressure warn/critical (30 s cooldown); 0 = core17 |
| `debug.xegfx_shmem_pool` | 128 | cap in MB, 0 = no pool (core16c) |

## Install (user; one change, one reboot)
```
U=~/hackintosh/usb/gpu-kernel-core18-20261219
sudo bash $U/install-core18.sh install     # core17 e280bd2b -> core18 (core17 saved to /var/db/hp-gpu-core18/), Aux KC rebuilt
# reboot
bash $U/verify.sh                          # no sudo
bash $U/verify.sh pressure                 # optional, no sudo: real pressure up to RAM-2 GB, stops at warn
```
- Prerequisite: core17 e280bd2b installed. It is, as checked on 12-19. The script refuses anything else, but it
  accepts core18 for a reinstall.
- Nothing else changes. BootKernelExtensions.kc is not touched.

## Verify (no sudo): `bash verify.sh [pressure [MB]]`
1. Status: `loaded: core18 ...`, `debug.xegfx_shmem_pool_policy = 1`.
2. Live desktop: `holds` over 5 s, expect a few MB, not ~32000 pages.
3. agebench (newbo 64 MB): most pages on the pool path, newbo about as fast as on core17.
4. 2 s after newbo ends: the pool is back to the desktop working set.
5. rtest and drawbench (core15 tools) must still be all correct.
6. `pressure` (opt-in): `tools/pressure` allocates incompressible memory until the level reaches warn, holds it
   for 20 s, then exits. newbo loops meanwhile, so the pool would fill.
   - Expect `holds 0`, `pressure ticks` rising, cooldown > 0, puts refused rising.
   - 32 s later newbo is served from the pool again.
   - Other apps may be compressed or swapped while it runs. It never goes past warn, on purpose: at critical,
     jetsam may kill apps.
   - Sudo alternative without real pressure: `sudo memory_pressure -S -l warn`, then run verify.sh. Expected, not
     checked: the simulated level shows up in the same sysctl.

## Rollback
- Runtime: `sudo sysctl debug.xegfx_shmem_pool_policy=0` (core17 rule) or `debug.xegfx_shmem_pool=0` (no pool).
- Kernel: `sudo bash $U/install-core18.sh rollback`. It installs core17 from /var/db/hp-gpu-core18,
  /var/db/hp-gpu-core17 or gpu-kernel-core17-20261219/core17. If none of those exist, core16c. Then reboot.
- Desktop does not come up: boot OCSAFE or Safe Mode, run the rollback, reboot.

## Risks
- New kernel code has passed build and checks only. It has not run in a kernel. The changes are small: the tick's
  list cut, one sysctl read per second from a thread call, and one comparison each in put and take. A list-cut bug
  would show as a leak, or as a panic in `xg_vm_run_destroy`.
- The pressure response takes up to 1 s, the tick period. The pool is at most 128 MB.
- `kern.memorystatus_vm_pressure_level` is a sysctl name, not a symbol. If a future macOS renames it, the read
  fails (-1) and the pool runs with the trim only. The pressure level shows as -1 in the counters.

## Files
- `core18/XeGfx.kext`, `patches/65-xegfx-core18.patch` (4 files: `xg_vm.c`, new `xg_vm_pool.h`, `xg_kext.cpp`,
  `Info.plist`), `build-core18.sh`, `install-core18.sh`, `verify.sh`, `SHA256SUMS`.
- `tools/`: `poolsim.c` (policy test), `pressure.c` (pressure inducer), `fullbuild.sh`. verify.sh uses newbo and
  agebench.sh from gpu-kernel-core17-20261219/tools.
- `measurements/`: `build-core18.txt`, `poolsim.txt`, `core17-live-before.txt`.
- Sources: `~/hackintosh/src/gpu-core18/tree18` (dev), `tree18-build` (from build-core18.sh), `gate17` (core17
  rebuilt).

## core18b (2026-12-20): thread shadow table (patch 66, 0.0.51)
Staged only, nothing installed. `core18b/XeGfx.kext` **03f3e350bd7423926551ec8081e687e237ed09c2d298a81a42ea4e200dd11fc0**
= core18 4999b3b2 + `core18b/66-xegfx-core18b.patch` (3 files: `xg_kern.c`, `xg_kext.cpp`, `Info.plist`).

### Evidence (running core17 e280bd2b, `debug.xegfx_shmem_t`)
- 12-19 22:40: 333 shadows, 0 lookups over 8 probes. ~23:05: 358, 0.
- 12-20 00:0x: 1665 shadows, 213,767,035 lookups over 8 probes (2,136,165,349 probes: 10.0 per long lookup).
- 12-20 01:32 (uptime 2:52): 1674 shadows, 213,853,817. Both numbers almost stopped growing after the 00:0x burst.

### Root cause (from source)
- `xg_curthread()` (`shim/src/fbsd/xg_kern.c`) keys a fixed 4096-slot, insert-only, linear-probing table on the
  XNU thread pointer. There is no deletion, so there are no tombstones and no rehash. Lookups are lock-free; that is
  correct only because slots go from empty to filled and never back.
- A shadow is never freed, on purpose. Lock words store td pointers (owner = curthread). `tdfind()` rechecks a td
  after it takes PROC_LOCK. FreeBSD's own thread zone is UMA_ZONE_NOFREE for the same reason. `kthread_exit` resets
  the shadow, and the next XNU thread at the same address reuses it. There is no KPI that reports when a foreign
  thread exits (WindowServer, GCD workqueue and thread-call threads), so those shadows cannot be removed. Freeing
  them would also create use-after-free paths. Removing shadows is therefore not the fix.
- XNU's `threads` zone is `ZC_SEQUESTER` and outside the data submap (xnu-12377 `osfmk/kern/thread.c:266`,
  `zalloc.c:3781`, `6949`). Its VA is never returned, and freed thread structs come back at the same addresses.
- So the number of shadows = distinct zone slots that ever ran FreeBSD-side code. That is not the live thread
  count. It grows with uptime and thread bursts, up to the zone's peak size, which is at most thread_max
  (`kern.num_threads` = 40960). It is not a leak of unbounded size.
- The 4096-slot table is smaller than that bound:
  - load 0.41 at 1674 shadows. A hot thread that got a slot 9-10 probes from home pays that on every lock, unlock
    and cond_resched. That gave the 213M long lookups at ~10 probes each.
  - Any zone peak over 4096 slots used by GPU threads would panic `xegfx: thread shadow table full`.

### Fix (patch 66)
- `XG_TD_BITS` 12 -> 16: 65536 slots, more than thread_max. Load stays <= 0.63 even if every slot of a full zone is
  used, and is ~0.03-0.08 on this desktop. The table cannot fill.
- 16 bytes per slot: `_xg_td` is 1 MB of `__bss`, checked with nm. It is zero-fill, mapped and wired when the kext
  loads, so no mapping is created at runtime.
- Nothing else changes in lookup, insert, hash (the Fibonacci hash now keeps the top 16 bits, `shrq $0x30` checked in
  `_xg_curthread`) or locking. No new allocation, lock or cross-CPU call.
- Counters: the line `core17 thread shadows: N, lookups over 8 probes L (P probes)` gains
  `; core18b: 65536 slots, max probe M`. N is the live shadow count: shadows are never removed, so all of them are
  live. Tombstones are always 0 by design, so there is no counter for them. M is the longest lookup seen, updated by
  CAS only when it grows.

### Lookup cost under churn, and races
- Churn does not add shadows once the zone's slots are covered: a new thread at a reused address finds the old shadow.
  The lookup is O(1) expected at load <= 0.08.
- No shadow is freed, so a free cannot race with a lookup. Inserts still go under `xg_td_lock` with interrupts off.
  They publish the key with a release store, and lookups read it with an acquire load.

### Proven (offline, no kernel)
- `core18b/tools/tdchurn.py` (`core18b/measurements/tdchurn.txt`; one thread, ~2 s) models the exact table and
  hash on XNU's zone behaviour: sequestered VA, 7-page chunks of 2744-byte elements, mostly-LIFO reuse. Load is
  3000 live threads with churn, a burst to 4500, then a burst to 6000.
  - 4096 slots: 1706 shadows give load 0.42, max probe 13, 0.3% of live GPU threads at >= 9 probes. This matches
    the live 1674 shadows with ~10-probe long lookups. At 3627 shadows: load 0.89, 16% at >= 9 probes, max 93. The
    burst to 6000 threads fills the table: **panic**.
  - 65536 slots, same run: up to 5089 shadows, load 0.08, 1.03 probes on average, max 3, 0 at >= 9 probes.
  - Worst case, zone filled to thread_max 40960 once: load 0.62, 1.85 probes on average, max 36, not full.
- Build (`core18b/measurements/build-core18b.txt`):
  - gate core18 = 4999b3b2, twice;
  - core18b 03f3e350 in two builds of the same tree. Builds 2 and 3 were run by hand at `taskpolicy -b` after
    `build-core18b.sh` was interrupted;
  - undefined symbols identical to core18 (463);
  - link, kpi and shadow checks ok (5515 defined);
  - no rendezvous or mp_cpus_call imports;
  - 71 compiler warnings, the same count as core18;
  - CFBundleVersion 0.0.51;
  - `codesign -v` ok.

### Expected (NOT proven: needs core18b loaded)
- `max probe` stays at 1-3. `lookups over 8 probes` stays at or near 0 at any uptime. The shadow count keeps rising
  slowly toward the number of zone slots in use (~3000-5000) and then levels off.
- Performance gain: small. It removes ~9 extra probes per lock op from hot threads that had unlucky slots, and it
  removes the panic risk. It does not change the pool or allocation timings.

### Install (user; one change, one reboot)
```
U=~/hackintosh/usb/gpu-kernel-core18-20261219
sudo bash $U/install-core18.sh install     # core17 or core18 (or core18b) -> core18b; Aux KC rebuilt
# reboot
bash $U/verify.sh                          # no sudo; status shows "loaded: core18b ..." and the shadow line
```
- Rollback: `sudo bash $U/install-core18.sh rollback` installs core17 e280bd2b, then reboot. OCSAFE or Safe Mode
  if the desktop does not come up. The table size is not a runtime switch (a slot depends on the table size).

### Not done
- No live load or churn test. An earlier tdchurn run and a full-speed build at the same time pushed load to 83-96
  and broke the user's Bluetooth audio. They were killed. Later builds and the simulator ran at background QoS.
- No tid check for stale shadow identity at reused addresses. That behaviour is unchanged (core16c design).
- Files: `core18b/{XeGfx.kext,66-xegfx-core18b.patch,build-core18b.sh,SHA256SUMS}`, `core18b/tools/tdchurn.py`,
  `core18b/measurements/{build-core18b.txt,tdchurn.txt}`. Sources: `~/hackintosh/src/gpu-core18b/` (`gate18`,
  `tree18b` dev, `tree18b-build` built).
