// usage: harness <dylib> <caps> <outdir> <listfile>   listfile lines: "<stage>\t<path.ll>"
// one forked child per module (dlopen in child), 30 s alarm; prints TSV: path rc len sha256 err
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <signal.h>
#include <sys/wait.h>
#include <CommonCrypto/CommonDigest.h>
typedef int (*tr_t)(const char*, const char*, unsigned char**, size_t*, char*, size_t);
typedef void (*caps_t)(unsigned);
static char *slurp(const char *p, size_t *n){FILE*f=fopen(p,"rb");if(!f)return 0;fseek(f,0,SEEK_END);long l=ftell(f);rewind(f);char*b=malloc(l+1);fread(b,1,l,f);b[l]=0;fclose(f);*n=l;return b;}
int main(int argc,char**argv){
  if(argc<5)return 2; const char*lib=argv[1]; unsigned caps=atoi(argv[2]); const char*outdir=argv[3];
  FILE*lf=fopen(argv[4],"r"); char line[4096];
  while(fgets(line,sizeof line,lf)){
    line[strcspn(line,"\n")]=0; char*tab=strchr(line,'\t'); if(!tab)continue; *tab=0; const char*stage=line,*path=tab+1;
    int pp[2]; pipe(pp); pid_t pid=fork();
    if(pid==0){
      close(pp[0]); alarm(30);
      void*h=dlopen(lib,RTLD_NOW); if(!h){dprintf(pp[1],"DLERR\t%s\n",dlerror());_exit(3);}
      tr_t tr=dlsym(h,"nvmtl_translate"); caps_t sc=dlsym(h,"nvmtl_translate_set_caps"); if(sc)sc(caps);
      size_t n; char*ll=slurp(path,&n); if(!ll){dprintf(pp[1],"NOFILE\n");_exit(4);}
      unsigned char*out=0; size_t ol=0; char err[512]={0};
      int rc=tr(ll,stage,&out,&ol,err,sizeof err);
      char hex[65]="-"; if(rc==0&&out){unsigned char d[32];CC_SHA256(out,ol,d);for(int i=0;i<32;i++)sprintf(hex+2*i,"%02x",d[i]);
        char op[1024];snprintf(op,sizeof op,"%s/%s.spv",outdir,hex);if(access(op,F_OK)){FILE*o=fopen(op,"wb");fwrite(out,1,ol,o);fclose(o);}}
      for(char*c=err;*c;c++)if(*c=='\n'||*c=='\t')*c=' ';
      dprintf(pp[1],"OK\t%d\t%zu\t%s\t%.200s\n",rc,ol,hex,err); _exit(0);
    }
    close(pp[1]); char buf[1024]={0}; ssize_t r=read(pp[0],buf,sizeof buf-1); close(pp[0]); int st; waitpid(pid,&st,0);
    buf[strcspn(buf,"\n")]=0;
    if(r<=0||strncmp(buf,"OK",2)) printf("%s\tCRASH\t%d\t-\t-\t%s\n",path,WIFSIGNALED(st)?WTERMSIG(st):WEXITSTATUS(st),buf);
    else printf("%s\t%s\n",path,buf+3);
    fflush(stdout);
  }
}
