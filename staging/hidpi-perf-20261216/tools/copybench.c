#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
#include <mach/mach_time.h>
static void nt(void *dst,const void *src,size_t n){uint64_t*d=dst;const volatile uint64_t*sp=src;
 for(size_t i=0;i<n/8;i+=8){uint64_t a0=sp[i],a1=sp[i+1],a2=sp[i+2],a3=sp[i+3],a4=sp[i+4],a5=sp[i+5],a6=sp[i+6],a7=sp[i+7];
 __asm__ volatile("movnti %1,%0":"=m"(d[i]):"r"(a0));__asm__ volatile("movnti %1,%0":"=m"(d[i+1]):"r"(a1));
 __asm__ volatile("movnti %1,%0":"=m"(d[i+2]):"r"(a2));__asm__ volatile("movnti %1,%0":"=m"(d[i+3]):"r"(a3));
 __asm__ volatile("movnti %1,%0":"=m"(d[i+4]):"r"(a4));__asm__ volatile("movnti %1,%0":"=m"(d[i+5]):"r"(a5));
 __asm__ volatile("movnti %1,%0":"=m"(d[i+6]):"r"(a6));__asm__ volatile("movnti %1,%0":"=m"(d[i+7]):"r"(a7));}
 __asm__ volatile("sfence":::"memory");}
int main(int c,char**v){size_t n=(size_t)atol(v[1]);char*s=aligned_alloc(4096,n),*d[3];for(int i=0;i<3;i++){d[i]=aligned_alloc(4096,n);memset(d[i],1,n);}memset(s,7,n);
 mach_timebase_info_data_t tb;mach_timebase_info(&tb);double t[60];
 for(int k=0;k<60;k++){memset(s,k,n);/* GPU-written source: not in cache */ char*fl=malloc(64<<20);memset(fl,k,64<<20);free(fl);
  uint64_t a=mach_absolute_time();nt(d[k%3],s,n);uint64_t b=mach_absolute_time();t[k]=(b-a)*tb.numer/tb.denom/1000.0;}
 double mn=1e9,mx=0,sm=0;for(int k=5;k<60;k++){if(t[k]<mn)mn=t[k];if(t[k]>mx)mx=t[k];sm+=t[k];}
 printf("%zu bytes: movnti min %.0f avg %.0f max %.0f us (%.1f GB/s avg)\n",n,mn,sm/55,mx,n/(sm/55)/1e3);return 0;}
