/*
 * poolsim.c: userspace test of the core18 shmem pool policy.  Compiles the kernel's own xg_vm_pool.h and models
 * the pool bookkeeping of fbsd/xg_vm.c (put: cooldown + cap; take: LIFO from the head, lowers low; tick: keep the
 * head runs whose pages fit in xg_vm_pool_keep(), low = kept).  Runs are 16 pages (64 KB), cap 128 MB.
 *   cc -O2 -I<tree>/gpu/xegfx/shim/include -o poolsim poolsim.c && ./poolsim
 */
#include <assert.h>
#include <stdio.h>
#include "xg_vm_pool.h"

#define RUN 16ul
#define CAP (128ul * 256)
#define S 1000000000ull
static unsigned long npages, low, nruns;
static unsigned long long used, cool, now, refused, drops, returned;
static int level = 1, policy = 1, pool_mb = 128;

static int put(void)		/* one freed run */
{
	if (pool_mb <= 0) return 0;
	if (!xg_vm_pool_open(policy, now, cool)) { refused++; return 0; }
	if (npages + RUN > CAP) { drops++; return 0; }
	npages += RUN; nruns++; used = now; return 1;
}
static unsigned long take(unsigned long want)	/* pages served from the pool */
{
	unsigned long n = 0;
	if (pool_mb <= 0) return 0;
	while (n < want && nruns) { nruns--; npages -= RUN; n += RUN; }
	if (n) used = now;
	if (npages < low) low = npages;
	return n;
}
static void tick(void)
{
	struct xg_vm_pool_tick t = { npages, low, now - used, policy ? level : 1, pool_mb, policy };
	unsigned long keep = xg_vm_pool_keep(&t, now, &cool), kept = 0;
	while (kept + RUN <= keep && kept < npages) kept += RUN;
	returned += npages - kept; npages = kept; nruns = kept / RUN; low = kept;
}
/* one second of a client that allocates and frees `mb` per frame, 60 frames */
static void second(unsigned long mb)
{
	for (int f = 0; f < 60; f++) {
		unsigned long want = mb * 256;
		take(want);
		for (unsigned long p = 0; p < want; p += RUN) put();
		now += S / 60;
	}
	tick();
}
#define MB(p) ((p) / 256)
int main(void)
{
	/* 1. desktop: 126 MB freed once (a big buffer), then 4 MB/frame churn: core17 holds 126 MB forever */
	policy = 0;
	for (int i = 0; i < 126 * 256 / RUN; i++) put();
	for (int s = 0; s < 10; s++) second(4);
	printf("desktop, policy 0 (core17): pool %lu MB after 10 s\n", MB(npages));
	assert(MB(npages) >= 126);
	policy = 1;
	for (int s = 0; s < 3; s++) second(4);
	printf("desktop, policy 1 (core18): pool %lu MB after 3 s\n", MB(npages));
	assert(MB(npages) <= 8);		/* the 4 MB per frame working set, rounded to runs */
	unsigned long before = returned;
	for (int s = 0; s < 3; s++) second(4);
	assert(returned - before <= 4 * 256 * 3);	/* steady churn: no repeated give-back of the working set */
	/* 2. newbo-like burst: 64 MB per iteration, 2 buffers in flight: the pool must keep it while active */
	for (int s = 0; s < 3; s++) second(64);
	printf("burst 64 MB/frame: pool %lu MB\n", MB(npages));
	assert(MB(npages) >= 64);
	/* 3. idle: drains within 2 ticks (core17: 1 s after the last use) */
	now += S; tick(); now += S; tick();
	printf("idle 2 s: pool %lu MB\n", MB(npages));
	assert(npages == 0);
	/* 4. pressure warn: everything back at the next tick, no pooling for 30 s, then back to normal */
	for (int s = 0; s < 2; s++) second(64);
	assert(npages > 0);
	level = 2; second(64);
	printf("pressure warn: pool %lu MB, refused %llu\n", MB(npages), refused);
	assert(npages == 0 && cool > now);
	level = 1;
	unsigned long long r0 = refused;
	for (int s = 0; s < 28; s++) second(64);
	assert(npages == 0 && refused > r0);	/* cooldown: puts refused, nothing pooled */
	for (int s = 0; s < 4; s++) second(64);
	printf("after cooldown: pool %lu MB\n", MB(npages));
	assert(npages > 0);
	/* 5. critical while pooling and policy 0 ignores pressure (core17 rule) */
	level = 4; second(64); assert(npages == 0);
	level = 4; policy = 0; cool = 0; second(64);
	assert(npages > 0);
	/* 6. off switch: pool_mb 0 empties at the next tick */
	policy = 1; level = 1; pool_mb = 0; tick(); assert(npages == 0);
	/* 7. pressure read failed (-1) = normal */
	pool_mb = 128; level = -1; for (int s = 0; s < 3; s++) second(64); assert(npages > 0);
	printf("poolsim: all checks passed\n");
	return 0;
}
