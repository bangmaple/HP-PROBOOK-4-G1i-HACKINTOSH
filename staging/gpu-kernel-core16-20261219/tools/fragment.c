// fragment MB SECONDS [KEEP_EVERY]: fragment free physical memory, then hold it for SECONDS.
// Touches MB of anonymous memory, then frees all pages except every KEEP_EVERY-th (default 2: every other page).
// The freed pages go back to XNU's free queues with a kept page between them, so free RAM has few physically
// contiguous runs left: what hours of uptime do to a contiguous allocator.  No sudo; exits (and frees) by itself.
// Build: clang -O2 -o fragment fragment.c
#include <mach/mach.h>
#include <mach/mach_vm.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

int main(int argc, char **argv)
{
	if (argc < 3) { fprintf(stderr, "usage: fragment MB SECONDS [KEEP_EVERY]\n"); return 2; }
	size_t mb = strtoul(argv[1], 0, 10), pg = 4096, n = mb << 8, keep = argc > 3 ? strtoul(argv[3], 0, 10) : 2;
	int secs = atoi(argv[2]);
	mach_vm_address_t a = 0;
	if (keep < 2 || mach_vm_allocate(mach_task_self(), &a, n * pg, VM_FLAGS_ANYWHERE) != KERN_SUCCESS) {
		fprintf(stderr, "fragment: allocation of %zu MB failed\n", mb); return 1;
	}
	for (size_t i = 0; i < n; i++) ((volatile char *)a)[i * pg] = (char)i;
	size_t freed = 0;
	for (size_t i = 0; i < n; i++)
		if (i % keep && mach_vm_deallocate(mach_task_self(), a + i * pg, pg) == KERN_SUCCESS) freed++;
	printf("fragment: touched %zu MB, freed %zu pages, keeping %zu (every %zu-th) for %d s\n", mb, freed, n - freed,
	    keep, secs);
	fflush(stdout);
	sleep(secs);
	return 0;
}
