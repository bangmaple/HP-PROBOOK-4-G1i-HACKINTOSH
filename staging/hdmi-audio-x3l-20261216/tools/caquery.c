/* caquery: read-only CoreAudio snapshot (devices, default in/out, data sources, volume, mute, running).
 *   caquery            print state
 *   caquery set-out S  make the first output device whose name contains S the default output (user-run capture only)
 * Build: clang -O2 -Wall -o caquery caquery.c -framework CoreAudio -framework CoreFoundation */
#include <CoreAudio/CoreAudio.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static AudioObjectPropertyAddress A(AudioObjectPropertySelector s, AudioObjectPropertyScope sc, UInt32 el)
{ AudioObjectPropertyAddress a = { s, sc, el }; return a; }

static void cfstr(CFStringRef s, char *buf, size_t n)
{ buf[0] = 0; if (s) { CFStringGetCString(s, buf, (CFIndex)n, kCFStringEncodingUTF8); CFRelease(s); } }

static void ca_devname(AudioObjectID d, char *buf, size_t n)
{ CFStringRef s = NULL; UInt32 sz = sizeof s; AudioObjectPropertyAddress a = A(kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, 0);
  if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &s)) s = NULL; cfstr(s, buf, n); }

static UInt32 u32(AudioObjectID d, AudioObjectPropertySelector sel, AudioObjectPropertyScope sc, UInt32 el, int *ok)
{ UInt32 v = 0, sz = sizeof v; AudioObjectPropertyAddress a = A(sel, sc, el);
  *ok = AudioObjectHasProperty(d, &a) && !AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &v); return v; }

static int nchan(AudioObjectID d, AudioObjectPropertyScope sc)
{ AudioObjectPropertyAddress a = A(kAudioDevicePropertyStreamConfiguration, sc, 0); UInt32 sz = 0; int n = 0;
  if (AudioObjectGetPropertyDataSize(d, &a, 0, NULL, &sz) || !sz) return 0;
  AudioBufferList *bl = malloc(sz); if (!AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, bl))
    for (UInt32 i = 0; i < bl->mNumberBuffers; i++) n += bl->mBuffers[i].mNumberChannels;
  free(bl); return n; }

static void fourcc(UInt32 v, char *o) { for (int i = 0; i < 4; i++) { char c = (v >> (24 - 8 * i)) & 0xff; o[i] = (c >= 32 && c < 127) ? c : '.'; } o[4] = 0; }

static void scope(AudioObjectID d, AudioObjectPropertyScope sc, const char *tag)
{
  int n = nchan(d, sc), ok; char f[5], buf[256];
  if (!n) return;
  printf("    %s: %d ch", tag, n);
  UInt32 ds = u32(d, kAudioDevicePropertyDataSource, sc, 0, &ok);
  if (ok) {
    AudioValueTranslation t; CFStringRef s = NULL; UInt32 sz = sizeof t;
    t.mInputData = &ds; t.mInputDataSize = sizeof ds; t.mOutputData = &s; t.mOutputDataSize = sizeof s;
    AudioObjectPropertyAddress a = A(kAudioDevicePropertyDataSourceNameForIDCFString, sc, 0);
    if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &t)) s = NULL; cfstr(s, buf, sizeof buf); fourcc(ds, f);
    printf(", datasource '%s' (%s)", f, buf);
    a = A(kAudioDevicePropertyDataSources, sc, 0); sz = 0;
    if (!AudioObjectGetPropertyDataSize(d, &a, 0, NULL, &sz)) printf(" of %u", (unsigned)(sz / 4));
  }
  for (UInt32 el = 0; el <= 2; el++) {
    Float32 v; UInt32 sz = sizeof v; AudioObjectPropertyAddress a = A(kAudioDevicePropertyVolumeScalar, sc, el);
    if (AudioObjectHasProperty(d, &a) && !AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &v)) printf(", vol[%u] %.3f", (unsigned)el, v);
  }
  UInt32 m = u32(d, kAudioDevicePropertyMute, sc, 0, &ok); if (ok) printf(", mute %u", (unsigned)m);
  printf("\n");
}

int main(int argc, char **argv)
{
  AudioObjectPropertyAddress a = A(kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, 0);
  UInt32 sz = 0; AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, NULL, &sz);
  int n = sz / sizeof(AudioObjectID); AudioObjectID *ids = calloc(n ? n : 1, sizeof *ids);
  AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &sz, ids);
  int ok; char name[256], uid[256];
  if (argc == 3 && !strcmp(argv[1], "set-out")) {
    for (int i = 0; i < n; i++) {
      ca_devname(ids[i], name, sizeof name);
      if (nchan(ids[i], kAudioObjectPropertyScopeOutput) && strstr(name, argv[2])) {
        AudioObjectPropertyAddress d = A(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0);
        OSStatus e = AudioObjectSetPropertyData(kAudioObjectSystemObject, &d, 0, NULL, sizeof ids[i], &ids[i]);
        printf("default output -> %s (%d)\n", name, (int)e); return e ? 1 : 0;
      }
    }
    fprintf(stderr, "no output device matching '%s'\n", argv[2]); return 1;
  }
  AudioObjectID dout = u32(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal, 0, &ok);
  AudioObjectID din = u32(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultInputDevice, kAudioObjectPropertyScopeGlobal, 0, &ok);
  AudioObjectID dsys = u32(kAudioObjectSystemObject, kAudioHardwarePropertyDefaultSystemOutputDevice, kAudioObjectPropertyScopeGlobal, 0, &ok);
  for (int i = 0; i < n; i++) {
    AudioObjectID d = ids[i]; char f[5];
    ca_devname(d, name, sizeof name);
    CFStringRef s = NULL; UInt32 z = sizeof s; AudioObjectPropertyAddress ua = A(kAudioDevicePropertyDeviceUID, kAudioObjectPropertyScopeGlobal, 0);
    if (AudioObjectGetPropertyData(d, &ua, 0, NULL, &z, &s)) s = NULL; cfstr(s, uid, sizeof uid);
    UInt32 tr = u32(d, kAudioDevicePropertyTransportType, kAudioObjectPropertyScopeGlobal, 0, &ok); fourcc(tr, f);
    UInt32 run = u32(d, kAudioDevicePropertyDeviceIsRunningSomewhere, kAudioObjectPropertyScopeGlobal, 0, &ok);
    UInt32 alive = u32(d, kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, 0, &ok);
    UInt32 hid = u32(d, kAudioDevicePropertyIsHidden, kAudioObjectPropertyScopeGlobal, 0, &ok);
    /* Bluetooth UIDs carry the device address: print only the transport for those */
    printf("dev %u '%s' uid %s transport %s running %u alive %u hidden %u%s%s%s\n", (unsigned)d, name,
           tr == kAudioDeviceTransportTypeBluetooth || tr == kAudioDeviceTransportTypeBluetoothLE ? "(bt, redacted)" : uid, f,
           (unsigned)run, (unsigned)alive, (unsigned)hid, d == dout ? " [DEFAULT OUT]" : "", d == dsys ? " [SYSTEM OUT]" : "", d == din ? " [DEFAULT IN]" : "");
    scope(d, kAudioObjectPropertyScopeOutput, "out");
    scope(d, kAudioObjectPropertyScopeInput, "in ");
  }
  return 0;
}
