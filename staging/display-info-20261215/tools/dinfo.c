#include <IOKit/IOKitLib.h>
#include <IOKit/graphics/IOGraphicsLib.h>
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
static void pr(const void *k, const void *v, void *ctx){
  char key[256]; CFStringGetCString(k,key,sizeof key,kCFStringEncodingUTF8);
  if (strcasestr(key,"serial")||strcasestr(key,"uuid")||strcasestr(key,"edid")) { printf("  %s = <omitted>\n",key); return; }
  CFStringRef d=CFCopyDescription(v); char buf[600]; CFStringGetCString(d,buf,sizeof buf,kCFStringEncodingUTF8); CFRelease(d);
  for(char*p=buf;*p;p++) if(*p=='\n') *p=' ';
  printf("  %s = %.400s\n",key,buf);
}
int main(){
  io_iterator_t it; IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOFramebuffer"), &it);
  io_service_t s; while((s=IOIteratorNext(it))){
    io_name_t n; IORegistryEntryGetName(s,n); printf("== %s\n",n);
    CFDictionaryRef d=IODisplayCreateInfoDictionary(s,0);
    if(d){ CFDictionaryApplyFunction(d,pr,NULL); CFRelease(d);} 
  }
}
