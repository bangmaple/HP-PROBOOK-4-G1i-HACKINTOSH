#!/usr/bin/env python3
"""Read-only scan: where do the -btleadvhfpcodec signatures (ForbiddenItlwmEnhanced 88c6b8c) occur in a bluetoothd binary?
Reports file offset, offset within the 4 KiB page (the kext only matches inside one page), and x86_64 slice."""
import sys, struct
SIGS = {
 'WBS':  bytes([0x55,0x48,0x89,0xe5,0xe8,0x31,0xfd,0x01,0x00,0x8b,0x88,0x34,0x03,0x00,0x00,0x8d]),
 'UWBS': bytes([0x55,0x48,0x89,0xe5,0x41,0x56,0x53,0x48,0x83,0xec,0x20,0xe8,0xde,0xfc,0x01,0x00]),
}
BM3 = bytes([0x45,0x31,0xff,0x80,0xfa,0x03,0x41,0x0f,0x94,0xc7,0x48,0x8b,0x06,0x42,0x8d,0x34,0x7d,0x02,0x00,0x00,0x00])
ALT2 = bytes([0x45,0x00,0xff,0x41,0x80,0xc7,0x02])
def slices(b):
    magic = struct.unpack('>I', b[:4])[0]
    if magic in (0xcafebabe,):
        n = struct.unpack('>I', b[4:8])[0]
        for i in range(n):
            cpu, sub, off, size, al = struct.unpack('>iiIII', b[8+20*i:28+20*i])
            yield cpu, off, size
    else:
        yield struct.unpack('<i', b[4:8])[0], 0, len(b)
def findall(b, s):
    i = b.find(s)
    while i >= 0:
        yield i; i = b.find(s, i+1)
for path in sys.argv[1:]:
    b = open(path, 'rb').read()
    for cpu, off, size in slices(b):
        if cpu != 0x01000007: continue
        sl = b[off:off+size]
        print(f'{path}: x86_64 slice off=0x{off:x} size={size}')
        for name, s in SIGS.items():
            hits = list(findall(sl, s))
            print(f'  {name}: {len(hits)} hit(s) ' + ' '.join(f'0x{h:x}(pg+0x{h%4096:x}{" CROSS" if h%4096+len(s)>4096 else ""})' for h in hits))
        hits = [h for h in findall(sl, BM3) if sl[h+0x26:h+0x26+len(ALT2)] == ALT2]
        bm3only = list(findall(sl, BM3))
        print(f'  BM3ALT: {len(bm3only)} first-sig hit(s), {len(hits)} full ' + ' '.join(f'0x{h:x}(pg+0x{h%4096:x}{" CROSS" if h%4096+0x26+7>4096 else ""})' for h in hits))
