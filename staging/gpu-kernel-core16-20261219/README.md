# gpu-kernel-core16-20261219: cheaper fresh GPU memory pages (shmem first bind)

Status (2026-12-19): staged only, nothing installed. XeGfx **core16** = core15 ac64dc48 + patch 62, version 0.0.46.
Reproducible: core15 rebuilt bit-for-bit first, then two identical core16 builds, **040640b9**.

| # | Finding | Proven / expected | Fix (switch) |
|---|---|---|---|
| 1 | The shim's 64 KB memset of every new shmem run zeroes memory that is already zero | PROVEN from source (XNU API contract, below) and on hardware (core15 zcheck: 39172 runs, 0 not already zero) | memset skipped (`debug.xegfx_shmem_memset` 0; 1 = core15) |
| 2 | The dominant cost (IOKit, 1012 ns/page after boot, 1588-2056 later) is XNU's contiguous-page search, and it grows as free RAM fragments | PROVEN on hardware with core15 loaded: tools/fragment raises iokit from 1610-1735 to 2009-2056 ns/page (2 rounds). The cause (cpm_allocate scanning vm_pages) is from source | - |
| 3 | Shmem pages do not need to be physically contiguous | PROVEN from source (i915 + shim, below) | page-granular allocation (`debug.xegfx_shmem_contig` 0; 1 = core15) |
| 4 | Page-granular allocation costs ~300 ns/page, and fragmentation does not change that | PROVEN for a user-space proxy (mlock of fresh memory: 278-325 ns/page, the same with the fragmenter). EXPECTED for core16 itself: needs a reboot | counters in `debug.xegfx_shmem_t` |

## 1. Why the memory is already zero (task 1)
The shim allocates every shmem run with `xg_vm_x_alloc()` = `IOBufferMemoryDescriptor::inTaskWithPhysicalMask(kernel_task,
kIODirectionInOut | kIOMemoryPhysicallyContiguous | kIOMemoryMapperNone, size, 0xfffffffffffff000)`.
Source: `~/hackintosh/downloads/xnu-src-20261215` (apple-oss-distributions xnu, iokit + osfmk). The running kernel is xnu-12377.161.1.
- `IOBufferMemoryDescriptor::initWithPhysicalMask`: a non-zero physical mask gives `highestMask` != 0. So the buffer
  takes the physical path, with or without `kIOMemoryPhysicallyContiguous`: `IOKernelAllocateWithPhysicalRestrict(kheap,
  capacity, highestMask, alignment, contig, ...)`.
- `IOKernelAllocateWithPhysicalRestrict` (IOLib.cpp): `kma_flags_t options = KMA_ZERO;` is set unconditionally on that
  branch. Then:
  - contiguous: `kmem_alloc_contig()` -> `kmem_alloc_contig_guard()` -> `cpm_allocate(..., kma_flags)`.
    `cpm_allocate` (vm_resident.c): `if (flags & KMA_ZERO) pmap_zero_page()` for every page;
  - not contiguous (core16; maxPhys above `gIOLastPage` is dropped): `kernel_memory_allocate(KMA_ZERO)` ->
    `kmem_alloc_guard_internal` -> `vm_page_alloc_list(flags)`: `if ((KMA_ZERO | KMA_NOENCRYPT) & flags) pmap_zero_page()`
    for every page.
- So the zeroing is part of the API contract on both paths, not something that happened in a sample. The shim's
  `memset` was a second zeroing (214-245 ns/page, 9-13 % of get_pages).
- Security: the guarantee holds only while the shim gets its shmem memory from `inTaskWithPhysicalMask` with a non-zero mask,
  or from `xg_vm_x_alloc_pages` (same call, no contiguous flag). Both places carry a comment that says so. Pages never
  come back from a pool: every page `xg_vm_alloc_shmem` hands out is fresh from IOKit, and a freed run goes back to
  IOKit. The single-page fallback `xg_vm_alloc_obj` is unchanged (it zeroes the page itself).
- `debug.xegfx_shmem_memset=1` puts core15's memset back (runtime). `debug.xegfx_shmem_zcheck=1` still works and checks
  each physical piece.

## 2. Contiguity: not needed, and it is what costs (task 2)
- Who uses the pages: i915 `shmem_sg_alloc_table()` (drm-kmod `i915_gem_shmem.c` l.179-190) starts a new sg entry
  whenever `folio_pfn(folio) != next_pfn`, and it falls back to `max_segment = PAGE_SIZE` itself. GGTT/PPGTT PTEs are
  written per 4 KB page from the sg list (dma = physical, MapperNone). So contiguity only merges sg entries.
- The shim does need each *run* to be contiguous (`struct xg_vm_run`: `pages[i]` = `pa + ptoa(i)`, the run trie is
  keyed by physical address, `PHYS_TO_DMAP` = `r->kva + (pa - r->pa)`). core16 keeps that rule. A page-granular
  allocation is cut into runs of physically adjacent pages. The runs share the IOKit buffer through the existing
  `xg_vm_hold` refcount (the pattern USER runs already use): one reference per run, and the last freed page of the
  last run releases the buffer.
- What contiguity costs (source, vm_resident.c `vm_page_find_contiguous`, used by `cpm_allocate`): a linear scan
  of the vm_pages array under the global `vm_page_queue` and free-list locks. It may steal in-use pages and yields
  every 1000 pages considered. The longer the machine runs, the fewer free runs there are and the longer the scan.
  It also holds the locks that every other page allocation in the system needs.
- Measured on hardware, core15 loaded, no sudo (`tools/agebench.sh`: `debug.xegfx_shmem_t` before/after `newbo 64 0`,
  the difference is that phase only; `measurements/agebench-core15-live.txt`, uptime ~4 h):

| phase | iokit ns/page | setup | zero | newbo 64 MB |
|---|---|---|---|---|
| quiet #1 / #2 | 1735 / 1610 | 40 / 34 | 245 / 241 | 45.1 / 41.8 ms |
| fragmented #1 / #2 (`tools/fragment 3072`) | 2009 / 2056 | 41 / 44 | 243 / 245 | 48.5 / 49.5 ms |

- Page-granular proxy (`tools/wireproxy 64 5000`: mlock() of fresh memory = XNU grabs, zero-fills and maps each page
  inside one call, as `kernel_memory_allocate(KMA_ZERO)` does; `measurements/wireproxy-live.txt`): quiet 325 / 295,
  fragmented 290 / 278 ns/page. It does not grow.
- core16 change (patch 62):
  - `xg_vm_x_alloc_pages()`: the same IOBMD call without `kIOMemoryPhysicallyContiguous`. It returns each page's
    physical address (`getPhysicalSegment`).
  - `xg_vm_run_alloc_scattered()` cuts the buffer into runs. `xg_vm_run_publish()` is factored out of
    `xg_vm_run_alloc()`, so contiguous and scattered runs go through the same publishing code.
  - `xg_vm_alloc_shmem()` walks the run list for zcheck, memset, insert and release. The release loop reads
    `next` and `npages` before a release can free the run.
  - `debug.xegfx_shmem_run` default 16 -> 64 pages (256 KB per IOKit call). The per-allocation overhead is spread
    over 4x more pages, and a bigger allocation no longer makes the scan harder. The allocation never goes past the
    object's end, and never past pages the object already has.
- Allocation context unchanged: the same vm object write lock as core14/15, which is the shim's sleepable rwlock
  (`xg_lock.c`: spin, then `xg_block`). No spinlock is held and preemption stays on. All new mallocs are M_NOWAIT
  with failure handled; on failure the existing halving loop and 60 s back-off apply.
- 64 KB / 2 MB GPU pages: with scattered pages, i915 will almost never find 64 KB-aligned 64 KB sg entries. Contiguous
  runs were only page-aligned, so that was rare before too. Possible small GPU TLB effect, not measured.

## Counters (one reboot gives data and fix; task 4)
- `debug.xegfx_shmem_t` (read-only, no sudo): the core15 lines plus
  `core16: contig C, memset M, N physical pieces (P pages per piece)`. P = how fragmented the pages IOKit returned are.
  "zero" in the runs line is ~0 when memset is 0.
- `tools/agebench.sh [MB] [ROUNDS]` (no sudo): per-phase ns/page quiet vs fragmented. On core16 it also prints pages per piece.
- A/B in the same boot (sudo, runtime): `debug.xegfx_shmem_contig=1 debug.xegfx_shmem_run=16 debug.xegfx_shmem_memset=1`
  = core15's allocation inside the core16 binary.

## Expected (NOT proven: needs core16 loaded)
- zero: 214-245 -> ~0 ns/page (memset off).
- iokit: ~1600-2050 ns/page (4 h uptime) -> roughly 300-600 ns/page, about the same quiet and fragmented.
- setup: 33-44 ns/page -> higher, from one run record + DMAP record + 2 trie inserts per physical piece. Worst case
  (1 page per piece) maybe ~300-400 ns/page. The piece counter will tell.
- newbo 64 MB fresh private buffer: 42-49 ms now (31.7 right after boot) -> expected ~15-25 ms, flat over uptime.
- Gemini / Graphite (fresh MSAA targets) and MotionMark Images (README of gpu-shader: "kernel fresh pages 1.48 us/page")
  should gain by the same per-page amount.

## Switches (all runtime, sudo, no reboot)
| sysctl | core16 default | core15 behaviour | meaning |
|---|---|---|---|
| `debug.xegfx_shmem_contig` | 0 | 1 | 0 = page-granular allocations cut into runs, 1 = physically contiguous runs |
| `debug.xegfx_shmem_memset` | 0 | 1 | 1 = zero new shmem pages again after IOKit's KMA_ZERO |
| `debug.xegfx_shmem_run` | 64 | 16 | pages per IOKit allocation (0/1 = one per page) |
| `debug.xegfx_shmem_zcheck` | 0 | 0 | diagnostic: was each new piece already zero? |
| `debug.xegfx_surf_sync`, `debug.xegfx_cond_resched` | 2, 0 | (core15, unchanged) | see core15 README |
| `debug.xegfx_shmem_t`, `debug.xegfx_build` | read-only | - | stage timing + pieces, build id |

## Build and reproducibility (no sudo)
- `bash build-core16.sh`:
  - copies `~/hackintosh/src/sleep-blank/tree13` and applies patch 60 (gemini-gpu) and patch 61 (core15);
  - gate: rebuilt core15 = **ac64dc48** (the installed one), PASSED;
  - applies `patches/62-xegfx-core16.patch` (5 files) and builds twice:
    **040640b92d547a410e850f051cbd699cf607da8340f207ce7f11d7e2fed4b178** both times. The dev tree build gives the same hash
    (`measurements/build-core16.txt`).
- Undefined symbols identical to core15 (no new imports: `inTaskWithPhysicalMask`/`getPhysicalSegment` were already used).
  Link/kpi/shadow checks ok. No rendezvous/xcall imports, and the patch adds no cross-CPU calls. CFBundleVersion 0.0.45 -> 0.0.46.
  `debug.xegfx_build` = "core16 gpu-kernel-core16-20261219 (core15 ac64dc48 + 62 ...)". `kmutil print-diagnostics`:
  only ownership and ad-hoc signature notes, the same as core15.
- core15 features kept unchanged: surf_sync 2, cond_resched skip, stage timing, zcheck.

## Install (user; one change, one reboot)
```
U=~/hackintosh/usb/gpu-kernel-core16-20261219
sudo bash $U/install-core16.sh install     # core15 ac64dc48 -> core16 (core15 saved to /var/db/hp-gpu-core16/), Aux KC rebuilt
# reboot
bash $U/verify.sh                          # no sudo
```
- Prerequisite: core15 ac64dc48 installed (it is, as of 12-19 21:3x). The script refuses anything else.
- Nothing else changes: XeMTL, ANV, boot args and OpenCore stay as they are. BootKernelExtensions.kc is not touched.

## Verify after the reboot (no sudo): `bash verify.sh`
- status: `loaded: core16 ...`, contig 0, memset 0, run 64.
- agebench: zero ~0; iokit far below core15's 1610-2056 and no rise in the fragmented phases; pieces per allocation shown.
- wireproxy for comparison; rtest and drawbench (core15 tools) must still be all correct.
- Then everyday use: Gemini load / Graphite, MotionMark Images; watch for corrupted or stale content in new buffers.
  That would mean non-zero pages, so check `debug.xegfx_shmem_zcheck=1` (sudo) shows "0 not already zero".

## Rollback
- Quick, runtime: `sudo sysctl debug.xegfx_shmem_contig=1 debug.xegfx_shmem_run=16 debug.xegfx_shmem_memset=1`
  (core15 behaviour in core16).
- Kernel: `sudo bash $U/install-core16.sh rollback` (core15 from /var/db/hp-gpu-core16, /var/db/hp-gpu-core15 or
  gpu-kernel-core15-20261219/core15), then reboot.
- Desktop does not come up: boot the OpenCore HP entry `OCSAFE` (XeGfx dormant) or Safe Mode, run the rollback, reboot.

## Risks
- New kernel code path (scattered runs: hold-shared IOKit buffer, run list). It passed build, link, kpi and shadow checks only. It has not
  run in a kernel. A bug here would be a panic or leak at the first GPU buffer after boot. Mitigations: runtime switch back to
  contiguous runs, and OCSAFE.
- memset off relies on the XNU contract quoted above (KMA_ZERO on both IOKit paths). A future XNU that dropped KMA_ZERO
  from `IOKernelAllocateWithPhysicalRestrict` would expose stale memory to GPU clients. Re-run the zcheck diagnostic after
  macOS updates.
- More run records (one per physical piece) use more shim memory: 104 B per vm_page plus a run and DMAP record per piece.

## Files
- `core16/XeGfx.kext`, `patches/62-xegfx-core16.patch`, `build-core16.sh`, `install-core16.sh`, `verify.sh`, `SHA256SUMS`.
- `tools/`: `fragment.c` (fragmenter), `wireproxy.c` (page-granular proxy), `agebench.sh` (per-phase ns/page),
  `newbo(.m)`, `fullbuild.sh` (copies from core15).
- `measurements/`: `agebench-core15-live.txt`, `wireproxy-live.txt`, `build-core16.txt`.
- Sources: `~/hackintosh/src/gpu-core16/tree16` (dev), `tree16-build` (from the recipe), `gate15` (core15 rebuilt).

## core16b (12-19 22:0x): fix for the boot panic in core16 040640b9

- Panic (12-19 21:46, every boot): page fault in `ct_write` <- `intel_guc_ct_send` <- `intel_guc_submission_enable`,
  write to CR2 = R12 + 0x1000, i.e. the second page of the vmap()ed GuC CT buffer.
- Cause: the shim's `vmap()` (`xg_vm_vmap_pa_cache`) maps a page list as a physical-range IOMemoryDescriptor; for a
  kernel map IOKit resolves only the first page of each range and the rest fault in on first touch (the M1 WC path
  already had to touch every page for this reason). i915 writes the CT ring with interrupts off
  (spin_lock_irqsave), where that fault cannot be serviced. core16's page-granular allocations made objects
  multi-range; core15's contiguous runs did not expose it.
- Fix (patch 63): touch every page of every vmap in sleepable context right after mapping (moved from the WC-only path
  into the common path). Version 0.0.47, build string "core16b".
- core16b 418f3c4b: reproducible (2 builds), imports identical to core16, link/kpi/shadow ok, no rendezvous imports.
  Not yet run on hardware. Broken core16a kept in broken-core16a/.

## core16c (12-19 22:1x): core16b still panicked (22:04)

- Same ct_write backtrace, but error code 3 (page present, write) instead of 2 (not present): core16b's read touch
  made the vmap page present read-only; the CT write still needed a write fault with interrupts off.
- Fix: the pre-touch is `lock orb $0` per page (write fault, byte unchanged, atomic vs other CPUs). Confirmed in the
  binary at xg_vm_vmap_pa_cache+... (0x8f5ec lock / orb $0x0,(%rcx,%rdx)).
- core16c 0561531a: reproducible (2 builds), imports identical, link/kpi/shadow ok. Version 0.0.48. core16b kept in
  broken-core16b/. Installer accepts installed core16a/core16b.
