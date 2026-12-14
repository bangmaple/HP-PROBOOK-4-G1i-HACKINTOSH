"""Print macOS version/build from an InstallAssistant.pkg (xar archive) without extracting it.
Usage: python3 -I pkg_version.py InstallAssistant.pkg
"""
import re, struct, sys, zlib

with open(sys.argv[1], 'rb') as f:
    magic, hsize, _ver, toc_c, toc_u, _alg = struct.unpack('>4sHHQQI', f.read(28))
    assert magic == b'xar!', 'not a xar/pkg file'
    f.seek(hsize)
    toc = zlib.decompress(f.read(toc_c)).decode('utf-8', 'replace')
    heap = hsize + toc_c
    # find the Distribution file entry and read it from the heap
    m = None
    for name in ('Distribution', 'PackageInfo'):
        for blk in re.findall(r'<file id="\d+">(.*?)</file>', toc, re.S):
            if f'<name>{name}</name>' in blk and '<data>' in blk:
                m = re.search(r'<data>(.*?)</data>', blk, re.S)
                break
        if m:
            break
    if not m:
        print('Distribution not found; TOC names:', re.findall(r'<name>([^<]+)</name>', toc)[:20])
        sys.exit(1)
    d = m.group(1)
    off = int(re.search(r'<offset>(\d+)</offset>', d).group(1))
    ln = int(re.search(r'<length>(\d+)</length>', d).group(1))
    enc = re.search(r'<encoding style="([^"]+)"', d).group(1)
    f.seek(heap + off)
    raw = f.read(ln)
    dist = (zlib.decompress(raw) if 'gzip' in enc or 'zlib' in enc else raw).decode('utf-8', 'replace')

for key in ('VERSION', 'BUILD'):
    m = re.search(rf'<key>{key}</key>\s*<string>([^<]+)</string>', dist)
    print(key, m.group(1) if m else '?')
m = re.search(r'<pkg-info[^>]*>', dist)
print(m.group(0) if m else dist[:400])
