# x15b: XeGfxAccel 0.1.28 (accelwarn-20261220), STAGED ONLY. Replaces broken 0.1.27.

Built twice, both 5308a517 (reproducible). Gate: unmodified X14 tree rebuilds to 9675c8b5. nm -u vs X14: only IOAccelSurface::set_id_mode import
disappears (now overridden); no new imports. kmutil print-diagnostics -p: Dependencies OK (only non-root ownership errors). 0 rendezvous symbols.
install.sh accepts only installed 9675c8b5 (refuses 0.1.27 8941e0a5: run ../rollback.sh first). rollback.sh puts 9675c8b5 back. No OC/config change.

## What changed vs X14 (only this)
NVSurface::set_id_mode override (nvrm-accel.cpp): logs the first 8 calls whose mode has bits in 0xff8073c0 ("accelwarn-20261220: ... mode 0x.. bits 0x.."),
then tail-jumps to IOAccelLegacySurface::set_id_mode (vtable slot 0xa08, the slot IOAccelSurface::externalMethod calls). Same behaviour as before: the warning stays,
but the next boot's log shows the exact bad bits. UNTESTED live.

## 0.1.27 panic analysis (3 panics 17:14/17:16/17:17: IOAccelResource2::unlock_vidmem+0x3a <- NMXResource::free+0xf1 <- update_shape+0x210, CR2=RDI=0x100000000)
0.1.27 added `if (this+0x178) unlock_vidmem(kernel_task)` to NVResource::free, assuming +0x178 is the kernel IOMemoryMap. Stock code (IOAcceleratorFamily2, SystemKC):
- unlock_vidmem(task) @0x14b8abae: `cmpq (%rax),%rsi` (kernel_task) ; `movq 0x178(%rbx),%rdi ; testq ; je ; movq (%rdi),%rax ; callq *0x28(%rax)` (release) ; `movq $0,0x178(%rbx)`.
  So it dereferences +0x178 as an OSObject*; the +0x3a fault is that `movq (%rdi),%rax` with rdi=0x100000000.
- lock_vidmem(task,uint) @0x14b887be stores the createMappingInTask result (a real IOMemoryMap*) into +0x178 (`movq %rax,(%rcx)` with rcx=&this[0x178]); only that path writes a pointer there.
- IOAccelResource2::init @0x14b860de zeroes it (`movq %rax,0x178(%rbx)`, rax=0) next to `+0x28 = 0x100000000`.
- free @0x14b86478: `cmpq $0,0x178(%rbx) ; je ; ... log "still locked by kernel. memory might leak"` : it only logs, never dereferences.
Conclusion: at free time +0x178 of the offending resource held the NON-pointer 0x100000000 (not a kernel mapping), so the stock warning fires on a scalar, not on a held
lock; my assumption was wrong. Our code never takes lock_vidmem(kernel_task) and never writes +0x178 (grep: no kernel_task lock/0x178 store in nvrm-accel.cpp); the writer of
the scalar was not found statically (family-internal or neighbouring overwrite). Stock free() only logs and continues, so the effect is one log line per boot (at worst one leaked object); NO change shipped for it.
