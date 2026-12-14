"""Patch XeGfx 0.0.44 (Honor build) hardcoded panel-timing fallback to the HP ProBook 4 G1i panel.

XeGfx's timing path: if it cannot measure the firmware raster (gTimingMeasured=0) it fills
gTimingWords / "measured-panel-timing" from immediates for Honor's OLED: 3120x2080@120, pclk 900.864 MHz.
On the HP 1920x1200 panel that mode leaves the screen black. Replace with the HP EDID DTD #1
(CMN 0x148d, from the Windows registry): 1920x1200@60.003, pclk 154.26 MHz.

13-word layout (u32): tag, pclk_hz, hactive, hsync_start, hsync_end, htotal,
                      vactive, vsync_start, vsync_end, vtotal, refresh_mhz, hpos, vpos
Usage: python3 -I patch_xegfx_timing.py <in XeGfx binary> <out binary>
Every patch site's original bytes are verified first; nothing is written on any mismatch.
"""
import struct, sys

HONOR = (0x4b350001, 900864000, 3120, 3331, 3335, 3400, 2080, 2201, 2202, 2208, 120000, 1, 1)
HP    = (0x4b350001, 154260000, 1920, 1968, 2000, 2080, 1200, 1210, 1216, 1236, 60003, 1, 0)


def q(lo, hi):
    return struct.pack('<Q', (hi << 32) | lo)


def movabs_sites(t):
    # (file offset of the 8-byte immediate, old words pair, new words pair). REX.W B8+r imm64.
    pairs = [(0x24db6a, 'rax', (10, 11)), (0x24db78, 'rcx', (8, 9)), (0x24db86, 'rdx', (6, 7)),
             (0x24db94, 'rsi', (4, 5)), (0x24dba2, 'rdi', (2, 3)), (0x24dbb0, 'r8', (0, 1))]
    return [(off + 2, q(HONOR[a], HONOR[b]), q(t[a], t[b]), reg) for off, reg, (a, b) in pairs]


def main(src, dst):
    d = bytearray(open(src, 'rb').read())
    sites = movabs_sites(HP)
    # vsync polarity word: "movl $0x1,-0x40(%rbp)" (C7 45 C0 imm32) and "movl $0x1,<rip>" (C7 05 disp32 imm32)
    sites.append((0x24dbbe + 3, struct.pack('<I', HONOR[12]), struct.pack('<I', HP[12]), 'vpos local'))
    sites.append((0x24dbef + 6, struct.pack('<I', HONOR[12]), struct.pack('<I', HP[12]), 'vpos global'))
    sites.append((0x32b890, struct.pack('<13I', *HONOR), struct.pack('<13I', *HP), '__const copy'))
    # cosmetic labels so logs say what is going on (same length, NUL padded)
    for old, new in [(b'firmware-raster-3120x2080', b'hp-edid-1920x1200-60hz'),
                     (b'firmware raster 3120x2080 (EDID said 2560x1600), read from pipe A',
                      b'HP ProBook 4 G1i panel CMN 148d 1920x1200@60 (patched fallback)')]:
        i = d.find(old)
        sites.append((i, old, new.ljust(len(old), b'\0'), 'label'))

    bad = [(hex(o), why) for o, old, new, why in sites if o < 0 or bytes(d[o:o + len(old)]) != old]
    if bad:
        sys.exit(f'ERROR: unexpected bytes at {bad} - wrong XeGfx build? nothing written')
    # opcode sanity for the movabs sites (48 B8+r / 49 B8 for r8)
    for o, old, new, why in sites[:6]:
        assert d[o - 2] in (0x48, 0x49) and 0xB8 <= d[o - 1] <= 0xBF, (hex(o), why)
    assert d[0x24dbbe:0x24dbc1] == b'\xc7\x45\xc0' and d[0x24dbef:0x24dbf1] == b'\xc7\x05'
    for o, old, new, why in sites:
        d[o:o + len(new)] = new
        print(f'patched {why:14} @ {o:#08x}')
    open(dst, 'wb').write(d)
    print(f'wrote {dst}: {HP[2]}x{HP[6]} pclk {HP[1]} htot {HP[5]} vtot {HP[9]} {HP[10]} mHz')


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
