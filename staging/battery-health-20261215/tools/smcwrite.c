// User-run test helper (needs sudo): write one byte to an SMC key, e.g. to test charge control
//   clang -o smcwrite smcwrite.c -framework IOKit && sudo ./smcwrite CH0B 02   (inhibit)  /  sudo ./smcwrite CH0B 00
//   sudo ./smcwrite BCLM 50   (decimal limit %)   /  sudo ./smcwrite BCLM 100   (off)
#include <IOKit/IOKitLib.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdint.h>
typedef struct { char major, minor, build, reserved[1]; uint16_t release; } SMCVers;
typedef struct { uint16_t version, length; uint32_t cpuPLimit, gpuPLimit, memPLimit; } SMCPLimit;
typedef struct { uint32_t dataSize, dataType; char dataAttributes; } SMCKeyInfo;
typedef struct { uint32_t key; SMCVers vers; SMCPLimit pLimitData; SMCKeyInfo keyInfo; char result, status, data8; uint32_t data32; unsigned char bytes[32]; } SMCParam;
static io_connect_t c;
static int call(SMCParam *in, SMCParam *out) { size_t o = sizeof(*out); return IOConnectCallStructMethod(c, 2, in, sizeof(*in), out, &o); }
int main(int argc, char **argv) {
  if (argc != 3 || strlen(argv[1]) != 4) { fprintf(stderr, "usage: smcwrite KEY value\n"); return 2; }
  uint32_t k = (uint32_t)argv[1][0]<<24 | argv[1][1]<<16 | argv[1][2]<<8 | argv[1][3];
  int isDec = !strcmp(argv[1], "BCLM");
  long v = strtol(argv[2], NULL, isDec ? 10 : 16);
  if (v < 0 || v > 255 || (isDec && v > 100)) { fprintf(stderr, "bad value\n"); return 2; }
  io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"));
  if (!s || IOServiceOpen(s, mach_task_self(), 0, &c)) { puts("no SMC"); return 1; }
  SMCParam in = {0}, out = {0};
  in.key = k; in.data8 = 9; if (call(&in, &out) || out.result) { printf("key %s not present (boot-arg -smcbmchg?)\n", argv[1]); return 1; }
  SMCKeyInfo ki = out.keyInfo; memset(&in, 0, sizeof in); memset(&out, 0, sizeof out);
  in.key = k; in.keyInfo = ki; in.data8 = 6; in.bytes[0] = (unsigned char)v;
  int r = call(&in, &out);
  printf("write %s=%ld -> kr %d result %d\n", argv[1], v, r, out.result);
  return (r || out.result) ? 1 : 0;
}
