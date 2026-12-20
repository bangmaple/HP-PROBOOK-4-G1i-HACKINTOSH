/*
 * pressure.c: raise macOS memory pressure from userspace (no sudo) until kern.memorystatus_vm_pressure_level reaches
 * warn (2), hold it, then free everything.  For verify.sh's core18 pool test.
 *   pressure MAX_MB HOLD_S
 * Allocates 256 MB steps filled with pseudo-random data (the compressor cannot shrink it), stops at warn or MAX_MB,
 * prints the level every second while holding, exits (all memory back) after HOLD_S.  Ctrl-C frees it too.
 * Never goes past warn on purpose: at critical, jetsam may start killing apps.
 */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/sysctl.h>
#include <unistd.h>
#include <time.h>

static int level(void)
{
	int v = -1; size_t l = sizeof(v);
	return sysctlbyname("kern.memorystatus_vm_pressure_level", &v, &l, NULL, 0) ? -1 : v;
}
int main(int argc, char **argv)
{
	long max = argc > 1 ? atol(argv[1]) : 0, hold = argc > 2 ? atol(argv[2]) : 15, mb = 0;
	uint64_t memsize = 0, x = 0x9E3779B97F4A7C15ull; size_t l = sizeof(memsize);
	sysctlbyname("hw.memsize", &memsize, &l, NULL, 0);
	if (max <= 0 || max > (long)(memsize >> 20)) { fprintf(stderr, "usage: pressure MAX_MB(1..%llu) HOLD_S\n", memsize >> 20); return 2; }
	printf("pressure: level %d at start, up to %ld MB\n", level(), max);
	while (mb < max && level() < 2) {
		uint64_t *p = malloc(256ul << 20);
		if (!p) break;
		for (size_t i = 0; i < (256ul << 20) / 8; i++) { x ^= x << 13; x ^= x >> 7; x ^= x << 17; p[i] = x; }
		mb += 256;
		if (mb % 2048 == 0) printf("  %ld MB, level %d\n", mb, level());
	}
	printf("pressure: holding %ld MB, level %d\n", mb, level()); fflush(stdout);
	for (long s = 0; s < hold; s++) { sleep(1); printf("  t+%lds level %d\n", s + 1, level()); fflush(stdout); }
	printf("pressure: released %ld MB\n", mb);
	return 0;	/* exit frees it all */
}
