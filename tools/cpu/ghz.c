/* CPU clock estimate: dependent imul chain (3-cycle latency each). Add-immediate chains are folded on these cores. */
#include <stdio.h>
#include <stdint.h>
#include <time.h>
static double now(void){struct timespec t;clock_gettime(CLOCK_MONOTONIC,&t);return t.tv_sec+t.tv_nsec*1e-9;}
int main(void){ for(int r=0;r<4;r++){ uint64_t x=3,n=100000000ULL; double t=now();
 for(uint64_t i=0;i<n;i++){ __asm__ volatile("imul %0,%0\n\timul %0,%0\n\timul %0,%0\n\timul %0,%0":"+r"(x)); }
 double d=now()-t; printf("%.2f GHz\n", n*12/d/1e9);} return 0;}
