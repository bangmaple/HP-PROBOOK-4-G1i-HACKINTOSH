"""Patch Honor's XeMTLDriver: nvmtl_pixfmt cases MTLPixelFormatGBGR422 (240) / BGRG422 (241) -> Vulkan
G8B8G8R8_422_UNORM / B8G8R8G8_422_UNORM, 2 B/px (were 'unsupported' -> newTextureWithDescriptor:iosurface: nil,
so 2vuy/yuvs camera frames drawn through these formats came out black).
Stubs live in the zero padding at the end of __TEXT (r-x); the two jump-table entries are redirected to them.
Usage: python3 -I patch_xemtl_422.py <in XeMTLDriver> <out>"""
import struct, sys
src, dst = sys.argv[1], sys.argv[2]
b = bytearray(open(src, 'rb').read())
FN, TABLE, NCASE, RET0, UNSUP = 0x5530, 0x59ec, 0x22c, 0x58e5, 0x58e8
CAVE = 0x132a00
# sanity: the function and table are what we disassembled
assert b[FN:FN + 6] == bytes.fromhex('c70100000000'), 'pixfmt prologue differs'
assert b[0x5536:0x553d] == bytes.fromhex('4881ff2b020000'), 'case range differs'
def entry(i): return TABLE + struct.unpack_from('<i', b, TABLE + 4 * i)[0]
assert entry(240) == UNSUP and entry(241) == UNSUP, 'entries 240/241 already patched or differ'
assert all(x == 0 for x in b[CAVE:CAVE + 0x40]), 'cave not free'
code = bytearray()
targets = {}
for case, vk in ((240, 1000156000), (241, 1000156001)):
    at = CAVE + len(code)
    targets[case] = at
    code += b'\xc7\x06' + struct.pack('<I', vk)          # movl $vk, (%rsi)
    code += b'\xc7\x02' + struct.pack('<I', 2)           # movl $2, (%rdx)
    jmp_at = CAVE + len(code)
    code += b'\xe9' + struct.pack('<i', RET0 - (jmp_at + 5))   # jmp ret0 (xor eax,eax; ret)
b[CAVE:CAVE + len(code)] = code
for case, at in targets.items():
    struct.pack_into('<i', b, TABLE + 4 * case, at - TABLE)
assert entry(240) == targets[240] and entry(241) == targets[241]
open(dst, 'wb').write(b)
print('patched: 240 ->', hex(targets[240]), '241 ->', hex(targets[241]))
