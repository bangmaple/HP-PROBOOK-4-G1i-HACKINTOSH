#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
#include <unistd.h>
#include <sys/time.h>
typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVers;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct { uint32_t key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo; char result, status, data8; uint32_t data32; unsigned char bytes[32]; } SMCParam;
static io_connect_t c;
static int call(SMCParam *in, SMCParam *out) { size_t o = sizeof(*out); return IOConnectCallStructMethod(c, 2, in, sizeof(*in), out, &o); }
static uint32_t k2u(const char *s) { return (uint32_t)s[0]<<24 | s[1]<<16 | s[2]<<8 | s[3]; }
static double rd(const char *k) {
  SMCParam in={0},out={0}; in.key=k2u(k); in.data8=9; if(call(&in,&out)||out.result) return -9999;
  SMCKeyInfo ki=out.keyInfo; memset(&in,0,sizeof in); memset(&out,0,sizeof out); in.key=k2u(k); in.keyInfo=ki; in.data8=5; if(call(&in,&out)||out.result) return -9999;
  char t[5]={ki.dataType>>24,ki.dataType>>16,ki.dataType>>8,ki.dataType,0};
  if(!strcmp(t,"flt ")){float f; memcpy(&f,out.bytes,4); return f;}
  if(!strcmp(t,"sp96")) return (int16_t)(out.bytes[0]<<8|out.bytes[1])/64.0;
  if(!strcmp(t,"sp78")) return (int16_t)(out.bytes[0]<<8|out.bytes[1])/256.0;
  if(!strcmp(t,"si16")) return (int16_t)(out.bytes[0]<<8|out.bytes[1]);
  if(!strcmp(t,"ui16")) return (uint16_t)(out.bytes[0]<<8|out.bytes[1]);
  return out.bytes[0];
}
int main(int argc,char**argv){
  io_service_t s=IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
  if(!s||IOServiceOpen(s,mach_task_self(),0,&c)){puts("no SMC");return 1;}
  int n=atoi(argv[1]); const char *keys[]={"PSTR","PDTR","PPBR","B0AC","B0AV","PCPT","PC0C"};
  printf("t"); for(int j=0;j<7;j++) printf(" %s",keys[j]); puts("");
  struct timeval t0,t; gettimeofday(&t0,0);
  for(int i=0;i<n;i++){ gettimeofday(&t,0); printf("%.1f",(t.tv_sec-t0.tv_sec)+(t.tv_usec-t0.tv_usec)/1e6);
    for(int j=0;j<7;j++) printf(" %.2f",rd(keys[j])); puts(""); fflush(stdout); usleep(500000);}
  return 0;}
