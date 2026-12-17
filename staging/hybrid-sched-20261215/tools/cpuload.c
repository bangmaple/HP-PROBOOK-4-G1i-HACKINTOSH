// cpuload: per-logical-CPU busy % via host_processor_info (no root, no sysctl).
// usage: cpuload <interval_s> <samples>   prints one line per sample + averages
#include <mach/mach.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
static int snap(unsigned long long *busy, unsigned long long *tot){
  natural_t n; processor_info_array_t a; mach_msg_type_number_t c;
  if(host_processor_info(mach_host_self(),PROCESSOR_CPU_LOAD_INFO,&n,&a,&c)) return -1;
  for(natural_t i=0;i<n;i++){unsigned int*t=(unsigned int*)&a[i*CPU_STATE_MAX];
    busy[i]=t[CPU_STATE_USER]+t[CPU_STATE_SYSTEM]+t[CPU_STATE_NICE];
    tot[i]=busy[i]+t[CPU_STATE_IDLE];}
  vm_deallocate(mach_task_self(),(vm_address_t)a,c*sizeof(int)); return (int)n;}
int main(int argc,char**argv){
  int iv=argc>1?atoi(argv[1]):2, ns=argc>2?atoi(argv[2]):10;
  unsigned long long b0[64],t0[64],b1[64],t1[64]; double acc[64]={0};
  int n=snap(b0,t0);
  printf("# cpu: "); for(int i=0;i<n;i++) printf("%4d",i); printf("\n");
  for(int s=0;s<ns;s++){ sleep(iv); snap(b1,t1); printf("%-7d",s);
    for(int i=0;i<n;i++){double d=t1[i]-t0[i]; double p=d?100.0*(b1[i]-b0[i])/d:0; acc[i]+=p; printf("%4.0f",p); b0[i]=b1[i]; t0[i]=t1[i];}
    printf("\n"); fflush(stdout);}
  printf("avg    "); for(int i=0;i<n;i++) printf("%4.0f",acc[i]/ns); printf("\n");
  return 0;}
