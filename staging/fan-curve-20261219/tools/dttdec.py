import struct,sys
d=open(sys.argv[1],'rb').read()
def table(key):
    k=d.find(key.encode()+b'\0'); p=k+len(key)+1
    t,ln=struct.unpack_from('<II',d,p); p+=8; end=p+ln
    out=[]
    while p<end:
        t=struct.unpack_from('<I',d,p)[0]; p+=4
        if t==4: v=struct.unpack_from('<Q',d,p)[0]; p+=8; out.append(v)
        elif t==8:
            l=struct.unpack_from('<Q',d,p)[0]; p+=8; out.append(d[p:p+l].rstrip(b'\0').decode('latin1')); p+=l
        else: out.append(('?',t)); break
    return out
for key in sys.argv[2:]:
    f=table(key); print(key,len(f))
    line=[]
    for x in f:
        if isinstance(x,str) and x and not x.startswith('\\') and line:
            print('  ',line); line=[]
        line.append(x if isinstance(x,str) else hex(x))
    print('  ',line)
