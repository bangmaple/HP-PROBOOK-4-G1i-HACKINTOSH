#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <string.h>
#include <stdint.h>
typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVers;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct { uint32_t key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo; char result, status, data8; uint32_t data32; unsigned char bytes[32]; } SMCParam;
static io_connect_t c;
static int call(SMCParam *in, SMCParam *out) { size_t o = sizeof(*out); return IOConnectCallStructMethod(c, 2, in, sizeof(*in), out, &o); }
static uint32_t k2u(const char *s) { return (uint32_t)s[0]<<24 | s[1]<<16 | s[2]<<8 | s[3]; }
static void u2k(uint32_t u, char *s) { s[0]=u>>24; s[1]=u>>16; s[2]=u>>8; s[3]=u; s[4]=0; }
int main(int argc, char **argv) {
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
    if (!s || IOServiceOpen(s, mach_task_self(), 0, &c)) { puts("no SMC"); return 1; }
    SMCParam in = {0}, out = {0};
    in.data8 = 7; in.key = k2u("#KEY"); call(&in, &out); // read key count via readKey path below
    memset(&in,0,sizeof in); memset(&out,0,sizeof out);
    in.key = k2u("#KEY"); in.data8 = 9; call(&in,&out); in.keyInfo = out.keyInfo; in.data8 = 5; call(&in,&out);
    uint32_t n = (uint32_t)out.bytes[0]<<24|out.bytes[1]<<16|out.bytes[2]<<8|out.bytes[3];
    for (uint32_t i = 0; i < n; i++) {
        memset(&in,0,sizeof in); memset(&out,0,sizeof out); in.data8 = 8; in.data32 = i; if (call(&in,&out)) continue;
        uint32_t key = out.key; char ks[5]; u2k(key, ks);
        if (argc > 1 && strncmp(ks, argv[1], strlen(argv[1]))) continue;
        memset(&in,0,sizeof in); memset(&out,0,sizeof out); in.key = key; in.data8 = 9; if (call(&in,&out)) continue;
        SMCKeyInfo ki = out.keyInfo; char ts[5]; u2k(ki.dataType, ts);
        memset(&in,0,sizeof in); in.key = key; in.keyInfo = ki; in.data8 = 5; memset(&out,0,sizeof out); if (call(&in,&out)) continue;
        printf("%s [%s] ", ks, ts);
        if (!strcmp(ts,"sp78") && ki.dataSize==2) printf("%.2f", ((int16_t)(out.bytes[0]<<8|out.bytes[1]))/256.0);
        else if (!strcmp(ts,"flt ") && ki.dataSize==4) { float f; memcpy(&f,out.bytes,4); printf("%.2f", f); }
        else if (!strcmp(ts,"fpe2")) printf("%.0f", (out.bytes[0]<<8|out.bytes[1])/4.0);
        else for (uint32_t b=0;b<ki.dataSize && b<8;b++) printf("%02x", out.bytes[b]);
        putchar('\n');
    }
    return 0;
}
