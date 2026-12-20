# gpu-kernel-core17-20261219: recycle freed GPU memory instead of re-allocating it from XNU

Status (2026-12-19): staged only, nothing installed. XeGfx **core17** = core16c 0561531a + patch 64, version 0.0.49.
Reproducible: core16c rebuilt bit-for-bit first (gate), then identical core17 builds, **e280bd2b**.

| # | Finding | Proven / expected | Fix (switch) |
|---|---|---|---|
| 1 | Where newbo's 64 MB first bind goes on core16c: IOKit 12.9 ms + run setup 3.5 ms + i915 loop outside grab 5.7 ms + grab hits 0.6 ms = get_pages, plus ~0.2 ms of binds | PROVEN on hardware (counter deltas, below) | - |
| 2 | The IOKit path (IOKit + setup, 782-1223 ns/page, 59-74 % of get_pages) is paid again for every freed and reallocated byte: a freed run goes back to XNU and the next buffer comes back through the same path | PROVEN from source and counters. Its cost varies run to run (newbo 22-31 ms) with XNU's free list (4870 free pages at one point) | core17 pool of freed runs (`debug.xegfx_shmem_pool` MB, 0 = core16c) |
| 3 | The thread-shadow hash (`xg_curthread()`, 3 calls per page in the get_pages loop) uses only address bits 4..15. XNU thread structs share those bits, so all shadows pile into at most 176 of 4096 slots | Defect PROVEN offline (XNU zone geometry + a model of the exact hash). Its share of the 298-523 ns/page outside grab is NOT proven | 64-bit Fibonacci hash (no runtime switch, see 3) |

## 1. Measurement (core16c, no sudo)
`measurements/newbo-delta-core16c.txt`: `debug.xegfx_shmem_t` and `debug.xegfx_eb` before and after one `newbo 64 0` run
(20 fresh 64 MB private buffers, uptime 6 min, newbo avg 26.95 ms):
- get_pages 1395 ns/page. Of that:
  - IOKit 787 and setup 214 (450 ns per physical piece, 2.10 pages per piece);
  - grab hits 36 and insert 11;
  - 347 ns/page outside grab.
- execbuffer: validate is all `v:pin`, and `v:pin` = get_pages + 3.8 ms over the 20 buffers. So PTE writes, sg build,
  DMA map and clflush (0 objects) are not where the time goes. Only fresh-page allocation and the i915 loop matter.
- `measurements/agebench-core16c-live.txt` (new tools/agebench.sh, 2 rounds, uptime 24 min):
  - newbo 22.3-31.2 ms;
  - get_pages 1126-1659 ns/page = iokit 680-858 + setup 102-365 + outside grab 298-386 (+ ~50 grab/insert).
  - The setup and iokit numbers swing by 2-3x between phases. The fragmenter phases were sometimes faster, because
    it frees 1.5 GB when it stops. So this cost depends on XNU's free list, not on our code.
- Outside grab is per page, not per object: 482-519 ns/page at 16 MB and 518-523 ns/page at 64 MB (12-19 22:2x,
  busier machine). Disassembly of that loop (i915 `shmem_sg_alloc_table` + LinuxKPI
  `linux_shmem_read_mapping_page_gfp`) shows, per page: `xg_curthread`, `sched_relinquish` (counter only),
  `_rw_wlock_cookie`, `vm_page_grab_valid` (timed as grab), `_rw_wunlock_cookie`. No other work.

## 2. Why the IOKit path is paid every frame, and the fix
- core16's `xg_vm_x_alloc_pages` = `IOBufferMemoryDescriptor::inTaskWithPhysicalMask` (xnu-12377 source,
  `~/hackintosh/downloads/xnu-src-20261215`):
  - `IOKernelAllocateWithPhysicalRestrict` -> `kernel_memory_allocate(KMA_ZERO)`, which grabs, zeroes, maps and
    wires each page;
  - then `kIOMemoryAutoPrepare` -> `prepare()` -> `wireVirtual()` -> `vm_map_create_upl(UPL_SET_IO_WIRE)` walks
    the same pages again;
  - then `getPhysicalSegment` once per physical piece.
  - On top of that, the shim's setup does per piece: a run record + DMAP record (2 M_NOWAIT mallocs), 2 trie
    inserts under the global `xg_vm_mtx`, and page records.
  - On free, all of it is undone: UPL commit, kmem_free, trie removes.
- GPU clients free and allocate the same sizes over and over: Graphite's MSAA targets every frame, MotionMark
  Images, newbo. Every freed byte went back to XNU and came straight back through that path. The path also gets
  slower when XNU's free list is low: page grabs then wait on reclaim (`vm_stat`: 4870 free pages, 6 M
  active+inactive at 22:24).
- Fix (patch 64, `fbsd/xg_vm.c`): a pool of freed shmem runs.
  - When the last page of a shmem run is freed, the run stays published (trie, DMAP range, IOKit buffer) and goes
    on a pool list, up to `debug.xegfx_shmem_pool` MB (default 128).
  - `xg_vm_alloc_shmem` takes pooled runs first. It re-creates their page records exactly as
    `xg_vm_run_publish` does (bzero + `xg_vm_page_init`) and **always** zeroes them with memset: the pages held
    another client's data. This memset does not depend on `debug.xegfx_shmem_memset`.
  - Misses use core16c's IOKit path unchanged. The zero-check diagnostic is skipped for pool hits, because pooled
    pages are dirty by design.
  - A thread call drains the pool (runs go back to IOKit) 1 s after the last put or take. So memory is only held
    while the GPU keeps allocating and freeing.
  - `debug.xegfx_shmem_pool=0` stops puts and takes, and the rest drains within 1 s: that is core16c.
  - A second free of a pooled page (nlive already 0) panics with "already free". Before core17 the run was gone
    by then and the same double free panicked in `xg_vm_page_release` ("does not own"). The pool keeps the run
    findable, so the check is kept explicitly, so that nlive cannot wrap.
- Contexts:
  - put: called from the page free path, which already took `xg_vm_mtx` and released IOKit buffers. Put takes only
    the new pool mutex (MTX_DEF) and may call `thread_call_enter1_delayed`.
  - take, re-init and memset: under the object write lock (the shim's sleepable rwlock), preemption on, no
    spinlock held, no allocation.
  - drain: thread call (sleepable), uses the existing `xg_vm_run_destroy`.
  - No new kernel mappings: pooled runs keep the mapping `kernel_memory_allocate` made, which is wired and fully
    populated (it is not a vmap of a physical range). No cross-CPU calls.

## 3. Thread-shadow hash (`fbsd/xg_kern.c`)
- `xg_curthread()` finds the FreeBSD `struct thread` of the running XNU thread in a 4096-slot open-addressing table.
  It runs in every shim lock and unlock and in every `cond_resched`: 3 times per page in the get_pages loop, plus
  RCU, critical sections and so on.
- core16c home slot: `((k >> 4) * 2654435761u) % 4096`. That is the low 12 bits of the product, so only address
  bits 4..15 count.
- XNU's `threads` zone (`zprint`: 2744-byte elements, 3122-3247 in use) packs elements from page-aligned chunks.
  So bits 4..15 take at most 16 x (elements per chunk) values: 64-176 of 4096.
- `tools/tdsim.py` (`measurements/tdsim.txt`) models the exact hash:
  - core16c: 1.8-3.5 probes per lookup at 300 shadows, 4-9 at 1000, 13-54 at 3247;
  - core17's `(k * 0x9E3779B97F4A7C15) >> 52`: 1.0-2.9.
- New counters: shadows made, and lookups that needed more than 8 probes.
- Not proven: how much of the 298-523 ns/page outside grab this was. At low uptime (few shadows) it may be small.
  core17's outside-grab number shows it, because nothing else in that loop changed.
- No runtime switch, on purpose: a shadow's slot depends on the hash used when it was inserted. Switching live would
  make running threads miss their shadow and get a second identity while they hold locks under the first. Rollback
  is core16c.

## Expected (NOT proven: needs core17 loaded)
- newbo 64 MB: pages freed by the previous iterations come back from the pool. pool path ~250 ns/page (memset ~214,
  measured as core15's zero stage, + take/init + insert) instead of 782-1223. get_pages ~550-700 ns/page.
  newbo 64 MB ~12-18 ms (core16c 22-31 ms).
- The hit rate depends on i915 freeing the old buffers before the next allocation (its free worker is
  asynchronous). The 128 MB cap covers two 64 MB buffers in flight. verify.sh prints the share of pages each path
  served. If the pool path share is low, the next step is the cap or i915's free timing, not more IOKit work.
- The outside grab part may drop if the hash was a large part of it.
- Gemini/Graphite and MotionMark Images (fresh targets every frame) should gain by the same per-page amount once warm.

## Counters and switches
- `debug.xegfx_shmem_t` (read-only, no sudo): core16c's lines, plus:
  - `core17 pool: M MB, holds P pages; hits H (Q pages): take, zero, insert (us, ns/page); puts, drops, drains`.
    The core16 `runs` line now counts IOKit allocations only.
  - `core17 thread shadows: N, lookups over 8 probes L (probes)`.
- `tools/agebench.sh [MB] [ROUNDS]` (no sudo, core16c or core17): per phase, get_pages, outside grab, IOKit path vs
  pool path in ns/page, and the share of pages each path served.

| sysctl | core17 default | core16c behaviour | meaning |
|---|---|---|---|
| `debug.xegfx_shmem_pool` | 128 | 0 | MB of freed shmem runs kept for reuse (drained 1 s after last use) |
| `debug.xegfx_shmem_contig`, `_memset`, `_run`, `_zcheck` | 0, 0, 64, 0 | same | unchanged (core16) |
| `debug.xegfx_surf_sync`, `debug.xegfx_cond_resched` | 2, 0 | same | unchanged (core15) |

## Build and reproducibility (no sudo)
- `bash build-core17.sh` (`measurements/build-core17.txt`):
  - copies `~/hackintosh/src/gpu-core16/tree16b`;
  - gate: rebuilt = core16c **0561531a** (the installed one), PASSED;
  - applies `patches/64-xegfx-core17.patch` (4 files: `xg_vm.c`, `xg_kern.c`, `xg_kext.cpp`, `Info.plist`) and
    builds twice: **e280bd2b234f33dafacbc272f14e5a76cd8cf87dd3c97c0ad88a2c940efd3b13** both times. The dev tree
    (`~/hackintosh/src/gpu-core17/tree17`) and a separate patch-applied tree (`tree17b`) give the same hash.
- Checks:
  - undefined symbols identical to core16c: thread_call and mutex functions were already imported;
  - link/kpi/shadow checks ok (463 imports, 5504 defined);
  - no rendezvous or xcall imports;
  - compiler and link warnings identical to core16c;
  - the hash constant and `shr $0x34` were checked in `_xg_curthread`.
- CFBundleVersion 0.0.48 -> 0.0.49. `debug.xegfx_build` = "core17 gpu-kernel-core17-20261219 (core16c 0561531a + 64 ...)".

## Install (user; one change, one reboot)
```
U=~/hackintosh/usb/gpu-kernel-core17-20261219
sudo bash $U/install-core17.sh install     # core16c 0561531a -> core17 (core16c saved to /var/db/hp-gpu-core17/), Aux KC rebuilt
# reboot
bash $U/verify.sh                          # no sudo
```
- Prerequisite: core16c 0561531a installed (it is, as of 12-19 22:1x). The script refuses anything else.
- Nothing else changes: XeMTL, ANV, boot args and OpenCore stay as they are. BootKernelExtensions.kc is not touched.

## Verify after the reboot (no sudo): `bash verify.sh`
- status: `loaded: core17 ...`, `debug.xegfx_shmem_pool = 128`.
- agebench: most pages on the pool path, get_pages well under core16c's 1126-1659 ns/page, newbo 64 MB under 22 ms.
- `newbo 0 0`, then rtest and drawbench (core15 tools) must still be all correct.
- After 2 s idle the pool line must show `holds 0 pages` and drains > 0.
- Thread shadows: lookups over 8 probes ~0.
- Everyday use: Gemini/Graphite, MotionMark Images. Watch for corrupted or stale content in new buffers: that would
  mean a pooled page reached a client without its memset. Turn the pool off (`sudo sysctl debug.xegfx_shmem_pool=0`)
  and report it.

## Rollback
- Quick, runtime: `sudo sysctl debug.xegfx_shmem_pool=0` (core16c allocation; the pool drains within 1 s).
- Kernel: `sudo bash $U/install-core17.sh rollback`. It installs core16c from /var/db/hp-gpu-core17 or
  gpu-kernel-core16-20261219/core16. If neither exists, core15 ac64dc48 from /var/db/hp-gpu-core16,
  /var/db/hp-gpu-core15 or gpu-kernel-core15-20261219/core15. Then reboot.
- Desktop does not come up: boot the OpenCore entry `OCSAFE` (XeGfx dormant) or Safe Mode, run the rollback, reboot.

## Risks
- New kernel code path (the pool: put on free, take on allocation, drain thread call). It passed build, link, kpi
  and shadow checks only. It has not run in a kernel. A bug here would be a panic or a leak at the first freed GPU
  buffer. Mitigations: `debug.xegfx_shmem_pool=0` at runtime, and OCSAFE.
- Memory: up to 128 MB stays wired while the GPU keeps allocating and freeing, and is released 1 s after that stops.
  There is no hook into XNU memory pressure. The cap is the bound.
- A stale freed page (a client still writing to a buffer after i915 freed it) would land in someone else's new
  buffer sooner than before, but only after the memset. Before core17 the same page went back to XNU and could reach
  any process.
- The hash change cannot be switched at runtime (section 3).

## Not done, and why
- Per-piece setup batching (one run record per IOKit allocation, batched trie inserts): with the pool, setup only runs
  on pool misses. If verify.sh shows a low pool share, this is the next step.
- `debug.xegfx_shmem_run` 64 -> 512 (fewer IOKit calls on misses): untested. Runtime A/B command in verify.sh.
- The rest of the outside-grab cost (rw lock/unlock + cond_resched per page in LinuxKPI/i915 code): measure core17 first.

## Files
- `core17/XeGfx.kext`, `patches/64-xegfx-core17.patch`, `build-core17.sh`, `install-core17.sh`, `verify.sh`, `SHA256SUMS`.
- `tools/`: `agebench.sh` (core17: per-path ns/page), `tdsim.py` (hash model), `newbo(.m)`, `fragment(.c)`,
  `wireproxy(.c)`, `fullbuild.sh` (from core16).
- `measurements/`: `newbo-delta-core16c.txt`, `agebench-core16c-live.txt`, `tdsim.txt`, `build-core17.txt`.
- Sources: `~/hackintosh/src/gpu-core17/tree17` (dev), `tree17b` and `tree17-build` (patch applied to a gate copy; build-core17.sh), `gate16c` (core16c rebuilt).
- `kmutil print-diagnostics`: ownership notes (user-owned staging dir) and "Bad code signature" (ad-hoc), identical to core16c's staged kext; dependencies OK; `codesign -v` ok.
