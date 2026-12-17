import sys, re, subprocess, os, collections
HK=os.path.expanduser("~/hackintosh")
umap={}
for l in open(sys.argv[1]):
    u,p=l.split(None,1); p=p.strip(); umap[u]=p if p.startswith("/") else os.path.join(HK,p)
def procs(path):
    cur=None; out=collections.OrderedDict()
    for l in open(path, errors="replace"):
        if l.startswith("Process:"):
            cur=l.split(None,1)[1].strip(); out[cur]=[]
        elif cur: out[cur].append(l.rstrip("\n"))
    return out
for t in sys.argv[2:]:
    txt=open(t,errors="replace").read()
    m=re.search(r"org\.watchthelight\.XeGfx \([^)]*\)\s+<([0-9A-F-]+)>",txt)
    if not m: print("==",t,"no XeGfx"); continue
    b=umap.get(m.group(1)); print("==",t,m.group(1)[:8])
    P=procs(t); allo=set(); per={}
    for name,lines in P.items():
        if name.startswith("kernel_task"): continue
        c=collections.Counter()
        for l in lines:
            mm=re.match(r"\s*\*?(\d+)\s+\?\?\? \(XeGfx \+ (\d+)\)",l)
            if mm: c[int(mm.group(2))]=max(c[int(mm.group(2))],int(mm.group(1))); allo.add(int(mm.group(2)))
        if c:
            note=next((l for l in lines if l.startswith("Note:")),"")
            ns=next((l for l in lines if l.startswith("Num samples:")),"")
            per[name]=(c,note.strip(),ns.strip())
    if not allo: continue
    offs=sorted(allo)
    r=subprocess.run(["atos","-o",b,"-arch","x86_64","-l","0"]+[hex(o) for o in offs],capture_output=True,text=True).stdout.split("\n")
    sym={o:re.sub(r" \(in XeGfx\)","",r[i]) for i,o in enumerate(offs)}
    for name,(c,note,ns) in per.items():
        fn=collections.OrderedDict()
        for o,n in sorted(c.items(),key=lambda x:-x[1]):
            f=sym[o].split(" + ")[0]
            if f not in fn: fn[f]=n
        print("  ",name,"|",ns,"|",note)
        print("     ", ", ".join(f"{f}:{n}" for f,n in list(fn.items())[:14]))
