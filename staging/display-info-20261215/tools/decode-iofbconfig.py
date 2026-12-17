#!/usr/bin/env python3 -I
"""Decode the userland mode table (IOFBConfig) of the internal framebuffer.
Usage: ioreg -r -a -c XeGfxIntelKMSFramebuffer -d 1 > fb.plist; python3 -I decode-iofbconfig.py fb.plist
flags: 0x1 valid 0x2 safe 0x4 default 0x200 notPreset 0x200000 mirror-only 0x1000000 airplay 0x2000000 native"""
import plistlib, struct, sys
d = plistlib.load(open(sys.argv[1], 'rb'))[0]
c = d['IOFBConfig']
print('dims', struct.unpack('<IIII', c['dims']), 'XeGfxPanelInfo', d.get('XeGfxPanelInfo'), 'version', d.get('XeGfxDisplayVersion'))
for m in c['IOFBModes']:
    w, h, rr, md, fl, iw, ih = struct.unpack_from('<IIiiIHH', m['DM'])
    t = m.get('TM', b'\0' * 96)
    hs, vs = struct.unpack_from('<II', t, 24)
    print('%#010x nominal %4dx%-4d %5.2fHz flags %#09x image %3dx%-3d mm  scaled-from %dx%d' % (m['ID'] & 0xffffffff, w, h, rr / 65536, fl, iw, ih, hs, vs))
