import sys,collections
B=sys.argv[1]
def rd(p): return [l.rstrip('\n') for l in open(B+'/'+p)]
take=set(rd('take.txt'))
cum={l.split('|')[0]:l.split('|')[2] for l in rd('cum2.txt')}
skipwhy={}
for h in 'c6f5aa00 ce65a39d 378bbd80'.split(): skipwhy[h]='comment/changelog/test-warning only'
for h in 'c832672a e1db743f 528bacd0'.split(): skipwhy[h]='debug env knob / kill switch, no bug fix'
for h in '25593798 7da362c4 26ca90ef 44a5b240 606e526e 33e9ae12 7da9f083'.split(): skipwhy[h]='new feature (ICB/tile/curve/pull interpolation); needs plugin+driver support we lack'
skipwhy['334bdeda']='one-module function-constant path; only useful with plugin opt-in NVMTL_FC_SPEC'
for h in '13210027 e9072443 e32fff25'.split(): skipwhy[h]='dispatch tail guard rework; coupled to plugin dispatch code (XeMTL lineage differs)'
skipwhy['66aab301']='behaviour change (hardware filter for pixel-coordinate samples), no reported failure; unproven'
skipwhy['790466b3']='NVK legacy userland staging'
five262={'ae01dfd4','7f9b7c8b','eaa605aa','4252c922','1631de48'}
def run(cats,subj,tag):
    cm={l.split('\t')[0]:l.split('\t')[1].split() for l in rd(cats)}
    out=[];cnt=collections.Counter()
    for l in rd(subj):
        h,d,s=l.split('|',2); dirs=cm.get(h,[])
        if tag=='262' and h in five262: v,w='take','translator fix (rebased onto fork tree, translator/ part only)'
        elif tag=='30' and h in take: v,w='take','translator bug fix, applies cleanly on fork tree'
        elif tag=='30' and h in cum:
            st=cum[h]
            if st=='PRESENT': v,w='skip','already present (same change in nvpick base / twin of 2.6.2 commit)'
            elif st=='CONFLICT': v,w='conflict','does not apply on fork tree: depends on commits not taken or restructured code; manual port needed if wanted'
            else: v,w='skip',skipwhy.get(h,'translator change not judged a fix for a failure we can hit')
        elif 'translator' in dirs: v,w='skip','translator commit (fork-equal or superseded)'
        elif 'plugin' in dirs: v,w='skip','plugin: NVMTL lineage; installed XeMTLDriver is a different binary-patched lineage, cannot rebuild/port'
        elif set(dirs)<= {'kexts','build','package','tools','vendor','dlss','nvk','gl','gpu-port','.github'} and dirs: v,w='skip-nv','NVIDIA-only (kexts/NVRM, build, nvk, gl on Mesa-NVK, tools)'
        else: v,w='skip-nv','docs/changelog/root files, NVIDIA-side'
        cnt[v]+=1; out.append('\t'.join([h,d,v,' '.join(dirs),w,s]))
    return out,cnt
for tag,cats,subj in (('262','cats262.tsv','subj262.txt'),('30','cats30.tsv','subj30.txt')):
    o,c=run(cats,subj,tag)
    open(B+'/verdicts-%s.tsv'%tag,'w').write('hash\tdate\tverdict\tdirs\treason\tsubject\n'+'\n'.join(o)+'\n')
    print(tag,len(o),dict(c))
