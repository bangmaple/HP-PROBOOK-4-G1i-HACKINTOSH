import sys,importlib.util
sys.argv=[sys.argv[0],sys.argv[1]]
exec(open(__import__('os').path.join(__import__('os').path.dirname(__import__('os').path.abspath(__file__)),'dttdec.py')).read().split('for key in sys.argv')[0])
f=table('/shared/export/apat')[1:]
rows=[f[i:i+6] for i in range(0,len(f),6)]
seen=set()
for r in rows:
    if r[4]=='NotifyPlatform':
        v=int(r[5]); 
        if v&8: dec=f"PNVN PSPS={v&7} MAXG={(v>>4)&0x7f} MING={(v>>11)&0x7f} NGM2={(v>>18)&1} FANS={(v>>19)&7} SFTY={(v>>22)&1} FOFF={(v>>23)&3}"
        else: dec=f"PNVO FANS={v&7} NVGT={(v>>4)&0x3f} MAXG={(v>>10)&0x7f} MING={(v>>17)&0x7f} PSPS={(v>>25)&7} FTWO={(v>>28)&7} SFTY={v>>31}"
        print(f"{r[0]:>5} {r[1]:<45} {v:#010x} {dec}")
