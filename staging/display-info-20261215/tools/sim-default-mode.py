#!/usr/bin/env python3 -I
"""Offline model of IOGraphicsLib's default-mode choice on this machine's live mode table.
Usage: ioreg -r -a -c XeGfxIntelKMSFramebuffer -d 1 > fb.plist; python3 -I sim-default-mode.py fb.plist
Logic follows IOFBLookDefaultDisplayMode (IOKitUser-1445, public): skip invalid and mirror-only
(0x200000|0x1000000) modes, prefer Safe, then rDefault (+1 default flag, +1 more for 0x8000xxxx ids,
-1 if narrower than 640), then (assumed, newer code) closest nominalWidth/imageWidth to target-default-ppmm,
else largest area. The ppmm step is a model: it reproduces today's 1600x1200 pick, which is the evidence for it."""
import plistlib, struct, sys
MIRROR = 0x200000 | 0x1000000
def modes(path, fix=False):
    d = plistlib.load(open(path, 'rb'))[0]
    out = []
    for m in d['IOFBConfig']['IOFBModes']:
        mid = m['ID'] & 0xffffffff
        w, h, rr, md, fl, iw, ih = struct.unpack_from('<IIiiIHH', m['DM'])
        t = m.get('TM')
        if t:
            hs, vs = struct.unpack_from('<II', t, 24); ha = struct.unpack_from('<I', t, 64)[0]; va = struct.unpack_from('<I', t, 80)[0]
        else: hs = vs = 0; ha, va = w, h
        if fix:  # PI1 kext: driver modes 1/3 native (+default on 1); every mode built on them gets 301x188 mm
            if iw == 340: iw, ih = 301, 188
            if iw == 293: iw = 250   # 4:3 pillarbox after IOFBSetImageSize
            if ih == 191: ih = 169
            if mid in (1, 3): fl |= 0x2000003 | (4 if mid == 1 else 0)
        out.append(dict(id=mid, w=w, h=h, rr=rr / 65536, fl=fl, iw=iw, ih=ih))
    return out
def pick(ms, ppmm=None):
    best = None; key = None
    for m in ms:
        if not (m['fl'] & 1) or (m['fl'] & MIRROR): continue
        rd = 0
        if m['w'] < 640 or m['h'] < 480: rd -= 1
        elif m['fl'] & 4: rd += 2 if m['id'] & 0x80000000 else 1
        if ppmm and m['iw']: closeness = -abs(m['w'] / m['iw'] - ppmm)
        else: closeness = m['w'] * m['h']
        k = (bool(m['fl'] & 2), rd, closeness, -abs(m['rr'] - 60))
        if key is None or k > key: key, best = k, m
    return best
if __name__ == '__main__':
    p = sys.argv[1]
    for fix in (False, True):
        for ppmm in (10.0699301, None):
            b = pick(modes(p, fix), ppmm)
            d = (b['iw'] ** 2 + b['ih'] ** 2) ** .5 / 25.4
            print('kext-PI1=%-5s target-default-ppmm=%-10s -> default id %#x %dx%d %.0fHz image %dx%d mm = %.1f-inch'
                  % (fix, ppmm, b['id'], b['w'], b['h'], b['rr'], b['iw'], b['ih'], d))
