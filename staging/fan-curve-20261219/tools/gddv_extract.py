import re,sys,lzma
src=open(sys.argv[1]).read().splitlines()
out=sys.argv[2]
i=0;n=0
while i<len(src):
    m=re.search(r'Buffer \((0x[0-9A-F]+)\)',src[i])
    if m and int(m.group(1),16)>0x400:
        size=int(m.group(1),16); data=bytearray(); j=i+1
        while len(data)<size and j<len(src):
            mm=re.match(r'\s*/\* [0-9A-F]+ \*/\s+(.*?)//',src[j])
            if mm:
                data+=bytes(int(x,16) for x in re.findall(r'0x([0-9A-F]{2})',mm.group(1)))
            j+=1
        if data[:2]==b'\xe5\x1f':
            k=data.find(b'REPO')
            try:
                d=lzma.decompress(bytes(data[k+4:]),format=lzma.FORMAT_ALONE)
            except Exception as e:
                d=None; print('line',i+1,'decomp fail',e)
            if d:
                open(f'{out}/gddv_{n}_L{i+1}.bin','wb').write(d); print('line',i+1,'size',size,'->',len(d)); n+=1
        i=j
    else: i+=1
