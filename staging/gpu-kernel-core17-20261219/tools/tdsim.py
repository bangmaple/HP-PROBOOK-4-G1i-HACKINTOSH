# simulate xg_curthread()'s open-addressing table: keys = XNU thread pointers in a zone of 2744-byte elements,
# chunks of P pages at random page-aligned kernel addresses; N distinct keys inserted, mean probes per hit.
import random, sys
E=2744; SLOTS=int(sys.argv[1]) if len(sys.argv)>1 else 4096
def h_old(k): return ((((k>>4)*2654435761) & 0xffffffff) % 4096) if SLOTS==4096 else None
def h_new(k, bits): return ((k*0x9E3779B97F4A7C15) & (2**64-1)) >> (64-bits)
def run(P, N, hf, slots):
    random.seed(P*100003+N)
    keys=set(); per=P*4096//E
    while len(keys)<N:
        base=0xffffff8000000000 + random.randrange(0, 1<<26)*4096
        keys.update(base+i*E for i in range(per))
    keys=list(keys)[:N]; random.shuffle(keys)
    t=[None]*slots; homes=set()
    for k in keys:
        s=hf(k); homes.add(s)
        while t[s] is not None: s=(s+1)%slots
        t[s]=k
    tot=0
    for k in keys:
        s=hf(k); p=1
        while t[s]!=k: s=(s+1)%slots; p+=1
        tot+=p
    return len(homes), tot/N
for P in (3,5,7,8):
    for N in (300,1000,2000,3247):
        ho,po=run(P,N,lambda k:(((k>>4)*2654435761)&0xffffffff)%4096,4096)
        hn,pn=run(P,N,lambda k:h_new(k,14),16384)
        hm,pm=run(P,N,lambda k:h_new(k,12),4096)
        print(f"P={P} N={N:5}: core16 hash {ho:4} home slots, {po:7.1f} probes/hit | fib64 4096: {pm:4.2f} | fib64 16384: {pn:4.2f}")
