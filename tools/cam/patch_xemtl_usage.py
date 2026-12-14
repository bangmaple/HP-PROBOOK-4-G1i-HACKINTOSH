"""Patch Honor's XeMTLDriver: -[XeMTLTexture usage] answers ShaderRead|ShaderWrite|RenderTarget (7) for a texture made
with MTLTextureUsageUnknown (0) instead of ShaderRead (1).

Why: CVMetalTextureCacheCreateTextureFromImage (CoreVideo/AVFoundation/CoreImage) makes its textures with usage Unknown.
On Apple drivers Unknown means "any usage"; XeMTL reported it as ShaderRead only, so CoreImage refused the texture as a
render destination ("-[CIRenderDestination initWithMTLTexture:commandBuffer:] texture usage must include
MTLTextureUsageShaderWrite" -> "The destination is nil") and Photo Booth showed black. CoreImage tests usage & ShaderWrite,
so answering 0 is not enough (tested); 7 is required.

Only the reported value changes. The stored _usage ivar (0x288) stays 0, so the driver's own Unknown handling is kept:
VkImages already carry COLOR_ATTACHMENT|SAMPLED|TRANSFER, and a compute write to an Unknown texture that has no native
storage view goes through the driver's optimal-tiled "storage twin" (that path tests the raw ivar, not -usage).

  0x32a2c  b8 01 00 00 00   movl $1, %eax   ->   b8 07 00 00 00   movl $7, %eax

Re-sign the output afterwards (codesign -f -s - <out>): the patch invalidates the page hashes.
Usage: python3 -I patch_xemtl_usage.py <in XeMTLDriver> <out>"""
import sys

if len(sys.argv) != 3:
    sys.exit(__doc__)
src, dst = sys.argv[1], sys.argv[2]
b = bytearray(open(src, 'rb').read())

FN = 0x32a00          # -[XeMTLTexture usage]  (__TEXT vmaddr 0 / fileoff 0, so file offset == address)
IMM = 0x32a2d         # imm32 of  movl $1, %eax  at 0x32a2c
OLD, NEW = 1, 7       # MTLTextureUsageShaderRead -> ShaderRead|ShaderWrite|RenderTarget


def getter(imm):
    return bytes.fromhex(
        '554889e5'              # push rbp; mov rbp, rsp
        '488b8788020000'        # mov rax, [rdi+0x288]        (_usage)
        '4885c0'                # test rax, rax
        '7402'                  # je +2
        '5dc3'                  # pop rbp; ret                (explicit usage -> as given)
        '488bbf08010000'        # mov rdi, [rdi+0x108]        (_parent)
        '4885ff'                # test rdi, rdi
        '740e'                  # je +14
        '488b359b511100'        # mov rsi, [rip+0x11519b]     (@selector(usage))
        '5d'                    # pop rbp
        'ff25d40a1000'          # jmp [rip+0x100ad4]          (objc_msgSend -> [_parent usage])
        'b8' + imm.to_bytes(4, 'little').hex() +   # mov eax, imm   (no parent, Unknown)
        '5dc3')                 # pop rbp; ret


if not (b[:4] == bytes.fromhex('cffaedfe') and b[4:8] == bytes.fromhex('07000001') and b[12:16] == bytes.fromhex('08000000')):
    sys.exit('not an x86_64 Mach-O bundle - refusing')
if b'-[XeMTLTexture usage]' not in b or b'storage twin: %ux%u VkFormat %u%s is written through an optimal-tiled storage copy' not in b:
    sys.exit('no XeMTLTexture usage symbol / storage-twin path in this binary - not the Honor XeMTLDriver, refusing')
n = len(getter(OLD))
cur = bytes(b[FN:FN + n])
if cur == getter(NEW):
    print('already patched: -[XeMTLTexture usage] answers %d for Unknown - output is an unchanged copy' % NEW)
elif cur == getter(OLD):
    b[IMM:IMM + 4] = NEW.to_bytes(4, 'little')
    assert bytes(b[FN:FN + n]) == getter(NEW)
    print('patched: 0x%x  movl $%d,%%eax -> movl $%d,%%eax  (-[XeMTLTexture usage] for MTLTextureUsageUnknown)' % (IMM - 1, OLD, NEW))
else:
    sys.exit('unknown XeMTLDriver: bytes at 0x%x are %s, expected the Honor -[XeMTLTexture usage] getter - refusing' % (FN, cur.hex()))
open(dst, 'wb').write(b)
print('wrote', dst, '- now: codesign -f -s -', dst)
