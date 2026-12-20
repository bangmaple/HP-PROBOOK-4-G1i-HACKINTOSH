import plistlib,sys,json
def load(p): return plistlib.load(open(p,'rb'))
def flat(d,pre=''):
    o={}
    if isinstance(d,dict):
        for k,v in d.items():
            if k in('PlatformInfo',): continue
            o.update(flat(v,pre+'/'+k))
    elif isinstance(d,list):
        o[pre]=d
    else: o[pre]=d
    return o
a=load(sys.argv[1]);b=load(sys.argv[2])
for sec in ('ACPI','Booter','Kernel','Misc','UEFI','NVRAM','DeviceProperties'):
    fa=flat(a.get(sec,{}),sec);fb=flat(b.get(sec,{}),sec)
    for k in sorted(set(fa)|set(fb)):
        if 'Add' in k.split('/')[-1] and isinstance(fa.get(k),list): continue
        if fa.get(k)!=fb.get(k):
            if k.endswith(('/Add','/Patch','/Delete','/Block','/Force','/Drivers','/Tools','/Entries')):continue
            print(k,'| WTL=',str(fa.get(k))[:200],'| OURS=',str(fb.get(k))[:200])
