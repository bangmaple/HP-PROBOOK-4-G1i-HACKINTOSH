// wireproxy PAGES ITERS: user-space proxy for core16's page-granular allocation.  mlock() of fresh anonymous memory
// makes XNU grab, zero-fill and map every page inside one system call (vm_map_wire -> vm_fault_wire), like
// kernel_memory_allocate(KMA_ZERO) does for the page-granular IOBufferMemoryDescriptor.  No contiguity is asked for,
// so its cost should not depend on how fragmented free RAM is.  Prints ns/page.  No sudo.
// Build: clang -O2 -o wireproxy wireproxy.c
#include <mach/mach.h>
#include <mach/mach_time.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>

int main(int argc, char **argv)
{
	size_t pages = argc > 1 ? strtoul(argv[1], 0, 10) : 64, iters = argc > 2 ? strtoul(argv[2], 0, 10) : 5000;
	size_t len = pages * 4096;
	uint64_t t = 0, t0;
	mach_timebase_info_data_t tb;
	mach_timebase_info(&tb);
	for (size_t i = 0; i < iters; i++) {
		mach_vm_address_t a = 0;
		if (mach_vm_allocate(mach_task_self(), &a, len, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) return 1;
		t0 = mach_absolute_time();
		if (mlock((void *)a, len) != 0) { perror("mlock"); return 1; }
		t += mach_absolute_time() - t0;
		munlock((void *)a, len);
		mach_vm_deallocate(mach_task_self(), a, len);
	}
	printf("wireproxy: %zu x %zu pages: %llu ns/page (grab + zero + map)\n", iters, pages,
	    (unsigned long long)(t * tb.numer / tb.denom / (iters * pages)));
	return 0;
}
