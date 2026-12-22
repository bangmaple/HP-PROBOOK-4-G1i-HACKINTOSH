# XeGfx 0.0.56 "xegfx-shrink-20261222": give idle GPU buffer memory back under memory pressure

Status: BUILT and STAGED, NOT installed. XeGfx 0.0.56, binary sha256 6a29c3b2147f887f10cfd7a6d5e4e504f92f0e6e210a8aa4bfa16be397c038ac
(two clean builds byte-identical). Install: `sudo bash install-shrink.sh install`, reboot. Rollback: `sudo bash install-shrink.sh rollback`, reboot.

## Problem and root cause (proven on the live 0.0.55 system)

1. Every page of an i915 GEM shmem buffer object (BO) is a page the XeGfx shim got from IOKit
   (`xg_vm_alloc_shmem` -> `IOBufferMemoryDescriptor`), i.e. wired kernel memory, for the life of the BO:
   `shim/src/fbsd/xg_vm.c` `vm_page_unwire()` says "no page queues: the last wiring of an object page leaves it in
   the object". Even after i915 puts a BO's pages (`shmem_sg_free_table` unwires them) the pages stay in the BO's
   `vm_object` and stay wired from XNU's point of view.
2. The Linux shrinker that would release them is compiled and registered (`linux_shrinker.c` puts it on
   `lkpi_shrinkers`, driven by FreeBSD's `vm_lowmem` event), but nothing on macOS ever fires `vm_lowmem`.
3. Even if it ran it would free nothing: i915's `can_release_pages()` only releases a WILLNEED BO when
   `get_nr_swap_pages() > 0`, and the shim's `swap_pager_status()` reports 0/0; the Metal plugin never marks BOs
   DONTNEED (binary, cannot change). `__shmem_writeback()` is an empty stub on FreeBSD.
4. Side finding: the core18 shmem-pool pressure trim is dead. `xg_vm_pressure_level()` reads
   `kern.memorystatus_vm_pressure_level` with in-kernel `sysctlbyname()`, which fails; live
   `debug.xegfx_shmem_t` shows "pressure level -1", so the 128 MB run pool never drains on pressure.

## Design

### A. Pressure source (event driven, KPI)
`mach_vm_pressure_level_monitor(boolean_t wait, unsigned int *level)` is exported in `com.apple.kpi.mach`
(checked with `kmutil libraries --undef-symbols` on a probe kext). With `wait=TRUE` it blocks on
`vm_pageout_state.vm_pressure_changed` until the kernel's `memorystatus_vm_pressure_level` differs from `*level`
(xnu osfmk/vm/vm_pageout.c). Levels: 0 normal, 1 warning, 2 urgent, 3 critical.

- A dedicated kernel thread (`kthread_run`, started when i915 registers its shrinker, i.e. after bring-up, when
  XeGfx can no longer unload) sleeps in that call. Zero cost while the level does not change.
- On warning or worse, and while `debug.xegfx_shrink=1`: one bounded shrink pass
  (warning 32768 pages = 128 MB, urgent 65536, critical 262144). While the level stays >= warning it repeats at
  most every 10 s (it re-reads the level with `wait=FALSE`), then goes back to sleeping.
- `xg_vm_pressure_level()` (core18 pool) switches to the same call with `wait=FALSE`, mapped to the dispatch values
  the pool expects (1 normal, 2 warn, 4 critical), so the pool trim works again.

### B. Which BOs (i915 overlay `gpu/xkpi/src/i915/i915_gem_shrinker.c`, MIT, copy of drm-kmod + XeGfx block)
The pass calls `i915_gem_shrink(NULL, i915, target, &scanned, I915_SHRINK_BOUND | I915_SHRINK_UNBOUND |
XG_SHRINK_SWAP)`. It is i915's own walk of `mm.purge_list` then `mm.shrink_list`, which already:
- takes only objects that are shrinkable (`i915_gem_object_is_shrinkable`, i.e. have pages and pages_pin_count
  == 0 beyond the list's own; pinned/scanout/CPU-mapped BOs are pinned and skipped),
- skips framebuffers (no `I915_SHRINK_ACTIVE`),
- trylocks the BO's dma_resv (never waits), unbinds only idle VMAs (`i915_gem_object_unbind` without
  `UNBIND_ACTIVE` returns -EBUSY for a VMA with an unsignaled fence: no GPU wait, no fence ignored), and
  `__i915_gem_object_put_pages` fails with -EBUSY if anybody still pins the pages.
New, only for passes carrying `XG_SHRINK_SWAP` (i915's internal shrinks keep today's behaviour):
- `can_release_pages()` also accepts a WILLNEED BO when it is plain shmem with struct pages
  (`obj->base.filp != NULL`, `i915_gem_object_has_struct_page`), not userptr, not imported
  (`import_attach == NULL`), not exported (`base.dma_buf == NULL`), and the switch is on.
- After `__i915_gem_object_put_pages()` succeeded (still holding the BO lock), the BO's `vm_object` goes to the
  shim's `xg_vm_object_swapout()` (C). The count returned is pages actually freed.

### C. Shim swap store (`shim/src/fbsd/xg_vm.c`)
Per `vm_object` a lazily made store in `object->un_pager.swp.swp_priv` (unused by the shim for OBJT_SWAP):
`IOMallocPageable(object size)` (pageable kernel memory, compressible and swappable by XNU) plus a wired bitmap
of stored pages. Hot path cost when there is no store: one NULL test in page insert.
- swapout (object write-locked, BO dma_resv held, pages already put by i915): for every resident page that is
  unwired, not busy, not user-held, valid: xbusy it; if all zero do not store (a new page comes back zeroed);
  else copy 4 KB to the store and set its bit; then remove and `vm_page_free` it (its IOKit run returns to the
  pool or IOKit when its last page goes; the pool now drains on pressure, A).
  Objects with a non-default memattr are skipped. Total store size capped at 1 GiB (the IOKit pageable map is
  4 GB, shared).
- swapin: in `xg_vm_insert_done()` (every page insert into an object, under the object lock), if the object has a
  store and the bit is set: copy back, clear the bit, mark the page all-valid and not PG_ZERO. `xg_vm_grab_valid`
  then zero-fills only pages that are still not valid (today it zero-fills every non-PG_ZERO page it allocated).
  When the last bit clears the store is freed.
- `vm_object_page_remove` without `OBJPR_CLEANONLY` (i915 truncate/purge) clears bits in its range;
  `xg_vm_object_destroy` frees the store.
- i915 already handles coherency for swapped-in pages on non-LLC parts: `__i915_gem_object_release_shmem` clflushes
  before release and sets `obj->cache_dirty` so the pages are flushed again before the GPU uses them.

### D. Switches and stats (`shim/src/xnu/xg_kext.cpp`)
- `debug.xegfx_shrink` (RW int, default 1): 0 = the thread never shrinks and swapout refuses.
- `debug.xegfx_shrink_stats` (RO string): marker, level, passes, scanned pages, objects and pages evicted, zero
  pages dropped, pages stored, pages restored, store bytes live, failures/skips.
- Marker string `xegfx-shrink-20261222` in the binary and in the stats string.

## What was implemented (diff: src-patch/xegfx-shrink-20261222.patch, 599 lines)
- `gpu/xegfx/shim/src/fbsd/xg_vm.c`: `struct xg_vm_swap`, `xg_vm_swap_room()`, `xg_vm_swap_in()` (called from
  `xg_vm_insert_done()` only when the object has a store), `xg_vm_swap_discard()` (from `vm_object_page_remove`
  without CLEANONLY), `xg_vm_swap_free()` (object destroy, last restore), `xg_vm_object_swapout()`; the two zero-fill
  sites (`xg_vm_grab_valid`, `vm_page_grab_iter` VM_ALLOC_ZERO) skip pages that are already valid (= restored).
  Counters and `xg_shrink_enable`, marker `xg_shrink_marker[] = "xegfx-shrink-20261222"`.
- `gpu/xegfx/shim/src/xnu/xg_kext.cpp`: `xg_vm_pressure_raw()` over `mach_vm_pressure_level_monitor`;
  `xg_vm_pressure_level()` (core18 pool) now uses it instead of the failing in-kernel sysctlbyname;
  sysctls `debug.xegfx_shrink` (RW) and `debug.xegfx_shrink_stats` (RO), added to gOids.
- `gpu/xkpi/src/i915/i915_gem_shrinker.c` (new overlay, + `gpu/xkpi/exclude.txt` line): XG_SHRINK_SWAP pass,
  `xg_shrink_swappable()`, pressure thread `xegfx-shrink` (`xg_shrink_main`, `xg_shrink_pass`), started from
  `i915_gem_driver_register__shrinker()`. Swap branch additionally requires
  `dma_resv_test_signaled(resv, DMA_RESV_USAGE_BOOKKEEP)` (no unsignaled fence of any kind; never waits).
  The thread stops itself (stats `thread -2`) after 10 consecutive KPI failures.
- `gpu/xegfx/tools/xnu-allow.txt`: IOMallocPageable, IOFreePageable (C callers). `kext/Info.plist`: 0.0.56.

## Verification done (build host, nothing loaded)
- fullbuild: 425 objects, 0 failures; no compiler warning in the new/changed code (the 71 warnings are the
  pre-existing ones of 0.0.55's tree). link.sh: `link check ok`, `kpi check ok (466 symbols)`, `shadow check ok`.
- `nm -u` vs installed 0.0.55: exactly three new imports, `_IOMallocPageable`, `_IOFreePageable`
  (com.apple.kpi.iokit) and `_mach_vm_pressure_level_monitor` (com.apple.kpi.mach); all public KPI (probe kext,
  `kmutil libraries --undef-symbols`). No rendezvous/mp_cpus_call import.
- `kmutil print-diagnostics -p`: `Dependencies: OK`. It also prints "Authenticating extension failed: Bad code
  signature" plus "Invalid ownership (501:20)": identical output for the installed-equivalent 0.0.55 build in
  tree19c-final (user-owned ad-hoc build); the installer chowns root:wheel and kmutil create is the real gate.
  `codesign -v` passes.
- Marker: `strings` finds "xegfx-shrink-20261222" (marker + sysctl descriptions); symbols `xg_shrink_main`,
  `xg_vm_object_swapout`, `xg_vm_swap_in`, `xg_vm_swap_room`, `xg_vm_pressure_raw` present.

## Race / safety review (own diff)
- shrinker vs get_pages/bind/fault: i915's walk trylocks the BO's dma_resv and holds it across unbind, put_pages
  and swapout; get_pages (and so every restore) runs under the same dma_resv, so a BO is never refilled while it is
  being emptied. CPU faults on XeGfx user maps cannot happen: `xg_map_mmap` pins pages for the mapping's life.
- pinned / scanout / CPU-mapped / exported / imported: pinned pages make the object non-shrinkable (not on the
  walk) and `__i915_gem_object_put_pages` returns -EBUSY; scanout tokens and user maps pin; framebuffers are skipped
  (no I915_SHRINK_ACTIVE); `import_attach`, `dma_buf`, userptr and non-shmem (no filp: stolen, internal) objects are
  refused, rechecked under the BO lock. An export that races in after the check maps pages only through get_pages,
  i.e. after the restore.
- GPU still using it: unbind without UNBIND_ACTIVE fails with -EBUSY for an active VMA; the swap branch also
  requires every dma_resv fence signaled. No wait anywhere, so no stall of the pressure thread on the GPU.
- page level: swapout runs under the vm_object write lock; a page is taken only unwired, not user-held, not
  NOFREE/fictitious, and after an exclusive-busy trylock, re-checked wired after the busy. Wiring needs the
  object lock, so no page can be wired between the check and `vm_page_iter_remove` + `vm_page_free`
  (`vm_page_free` panics on a wired page; this ordering is why it cannot be reached).
- lock order: xg_shrink_mtx (only this thread) -> i915 obj_lock spin (dropped before anything sleeps) -> dma_resv
  (trylock) -> vm->mutex (unbind, as upstream scan) -> vm_object lock -> XNU VM (IOMallocPageable, fault on the
  store). get_pages has the same order dma_resv -> vm_object lock -> IOKit allocation. The shim's rw/mutex locks
  block (xg_lock.c), so faulting the pageable store while holding the vm_object lock is legal; no spin lock and no
  critical section is held (the i915 walk drops obj_lock before locking the BO; shmem get_pages holds no spin lock).
- the store is allocated before the copy with the object unlocked (IOMallocPageable may sleep); a second swapout
  of the same object that loses the install race frees its store. A restore clears the bit before the page is
  marked valid; the last restore frees the store. Truncate/purge (`vm_object_page_remove` w/o CLEANONLY) drops
  stored pages; object destroy frees the store before its pages.
- no-pressure cost: one `type == OBJT_SWAP && swp_priv != NULL` test per page insert, one `vm_page_all_valid`
  test at the two zero-fill sites; the thread sleeps in the kernel until the pressure level changes.
- Behaviour change without pressure: none. With pressure: the core18 run pool now also drains (it was meant to;
  its level read was broken).

## Proven vs unproven
Proven (static, on this host): root causes 1-4 above (code + live `debug.xegfx_shmem_t` "pressure level -1"),
the build, the imports, the marker, reproducibility.
NOT proven (needs the user's boot):
- the raw level values: Normal=0, Warning=1, Urgent=2, Critical=3 are taken from xnu's vm_pageout.c usage, the
  enum definition is not in the local xnu tree. Check: at idle `debug.xegfx_shrink_stats` must show
  `raw now 0` while `sysctl -n kern.memorystatus_vm_pressure_level` shows 1.
- how much the Metal plugin's working set refaults: ANV-style drivers pass every BO of a context in each submit,
  so BOs of an active app come back on its next submit (cost: copy-back + rebind). Gains come from idle apps and
  WindowServer surfaces of hidden windows. Sustained warning re-runs a 128 MB pass every 10 s.
- that i915 tracks BOs on `mm.shrink_list` the way upstream does on this port (it should: same code).

## Test plan (user-run, after reboot into 0.0.56)
1. Load check: `kmutil showloaded --list-only | grep -i xegfx` shows org.watchthelight.XeGfx 0.0.56.
   `sysctl -n debug.xegfx_shrink_stats` first line starts `xegfx-shrink-20261222: enable 1, thread 1, level 0 (raw now 0)`.
   `sysctl -n debug.xegfx_shmem_t | tail -1` now shows `pressure level 1` (was -1).
2. Baseline: `vm_stat | grep wired` (pages wired down x 4 KB) and Activity Monitor > Memory "Wired Memory".
3. Force pressure safely, user-run, short: `sudo memory_pressure -l warn` (it allocates until warning, holds,
   then frees; Ctrl-C ends it). Do not use `-l critical` first. Leave Safari/other GPU apps idle in background.
4. During/after: `sysctl -n debug.xegfx_shrink_stats`: expect `wakeups >= 1`, `passes >= 1`, `swapout: objects N,
   freed P pages (zero Z, stored S)`, `store K KB live` about S*4; `vm_stat` wired drops by roughly P*4 KB
   (target per pass 128 MB at warning). Then use the idle apps again: `restored` grows, no corruption, no hang.
5. Kill switch: `sudo sysctl debug.xegfx_shrink=0` stops new passes and swapouts (stored pages still restore).
6. Rollback: `sudo bash install-shrink.sh rollback`, reboot (restores 0.0.55 + the Aux KC backed up in
   /var/db/hp-xegfx-shrink-20261222). If the system does not boot to the desktop: boot with the previous
   OpenCore profile/safe mode and run the rollback from Terminal; the change is only in the Aux KC.
Signs of trouble: GPU hang or visual corruption right after step 3 (a restore gave wrong data), panics naming
`xg_vm_object_swapout` / `xg_vm_swap_in` / `vm_page_free`, or `errors` growing in the stats.

## Build / verify / stage
Copy of `~/hackintosh/src/gpu-core19c/tree19c-final` (sha-gated: its out/XeGfx.kext == installed 0.0.55
fe9c28b2...) at `~/hackintosh/src/xegfx-shrink/tree`, built with
`~/hackintosh/usb/display-power-20261220/tools/fullbuild.sh`, version 0.0.56. Checks: two builds byte-identical,
marker present, `nm -u` diff vs 0.0.55 = only KPI symbols, `kmutil print-diagnostics -p`, codesign -v.
