#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
static OSStatus proc(AudioObjectID d,const AudioTimeStamp*n,const AudioBufferList*i,const AudioTimeStamp*it,AudioBufferList*o,const AudioTimeStamp*ot,void*c){for(UInt32 k=0;k<o->mNumberBuffers;k++)memset(o->mBuffers[k].mData,0,o->mBuffers[k].mDataByteSize);(*(int*)c)++;return 0;}
int main(int argc,char**argv){AudioObjectID dev=atoi(argv[1]);int calls=0;AudioDeviceIOProcID id;OSStatus e=AudioDeviceCreateIOProcID(dev,proc,&calls,&id);printf("create %d\n",(int)e);e=AudioDeviceStart(dev,id);printf("start %d\n",(int)e);
sleep(13);system("ioreg -rw0 -c VoodooHDADevice | grep -o '\"VoodooHDA-HDMI\" = \"[^\"]*' | sed 's/.*| //'");printf("ioproc calls %d\n",calls);AudioDeviceStop(dev,id);AudioDeviceDestroyIOProcID(dev,id);return 0;}
