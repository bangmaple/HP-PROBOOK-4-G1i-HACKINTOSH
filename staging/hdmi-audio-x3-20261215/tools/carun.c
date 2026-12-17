#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <string.h>
static void str(AudioObjectID d, AudioObjectPropertySelector s, char *o, int n){CFStringRef r=NULL;UInt32 z=sizeof(r);AudioObjectPropertyAddress a={s,kAudioObjectPropertyScopeGlobal,kAudioObjectPropertyElementMain};o[0]=0;if(!AudioObjectGetPropertyData(d,&a,0,0,&z,&r)&&r){CFStringGetCString(r,o,n,kCFStringEncodingUTF8);CFRelease(r);}}
static UInt32 u32(AudioObjectID d, AudioObjectPropertySelector s, AudioObjectPropertyScope sc){UInt32 v=0,z=4;AudioObjectPropertyAddress a={s,sc,0};AudioObjectGetPropertyData(d,&a,0,0,&z,&v);return v;}
int main(){AudioObjectPropertyAddress a={kAudioHardwarePropertyDevices,kAudioObjectPropertyScopeGlobal,0};UInt32 z=0;AudioObjectGetPropertyDataSize(kAudioObjectSystemObject,&a,0,0,&z);AudioObjectID ids[64];AudioObjectGetPropertyData(kAudioObjectSystemObject,&a,0,0,&z,ids);
UInt32 def=u32(kAudioObjectSystemObject,kAudioHardwarePropertyDefaultOutputDevice,kAudioObjectPropertyScopeGlobal);
for(int i=0;i<(int)(z/4);i++){char n[256];str(ids[i],kAudioObjectPropertyName,n,256);if(strstr(n,"AirPods"))continue;
printf("%u '%s' default=%d running=%u hidden=%u\n",ids[i],n,ids[i]==def,u32(ids[i],kAudioDevicePropertyDeviceIsRunningSomewhere,kAudioObjectPropertyScopeGlobal),u32(ids[i],kAudioDevicePropertyIsHidden,kAudioObjectPropertyScopeGlobal));}}
