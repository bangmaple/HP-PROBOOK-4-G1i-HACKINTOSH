"""Patch Honor's XeMTLDriver (installed d7b6dcaa = 422 + usage patches): Core Animation's client-storage images
go stale in WindowServer (half-drawn / old text while scrolling, until the row is redrawn as a new image).

Why (proven in harness/castore.swift, same API path as WindowServer):
  CA::OGL::MetalContext::copy_image_to_texture makes a texture over the image's bytes with
  -[MTLIOAccelDevice newTiledTextureWithBytesNoCopy:...] -> [[XeMTLBuffer alloc] initStandinWithDevice:bytesNoCopy:...]
  -> newTiledTextureWithDescriptor:..., and marks it zero-copy. When the client redraws those bytes in place,
  CA::OGL::MetalContext::update_image (and SkyLight's MetalTiledBacking::RenderToDestination) only send
  -[MTLTexture didModifyData]. XeMTL never sees the new bytes:
   1. initStandin's "stand-in pool" (images up to 1 MiB) copies the bytes ONCE into a buffer of its own and keeps no
      pointer to them, so nothing can ever refresh it;
   2. larger (and pool-less) stand-ins over memory WindowServer can only read are copied, and Honor's
      "read-only no-copy skip" never re-copies them (only -[MTLBuffer didModifyRange:] would);
   3. -[XeMTLTexture didModifyData] does not exist: the forwarder logs "SPI-STUB ... NOT IMPLEMENTED" and drops it.

Patch (two changes, nothing else moves):
  A. initStandin: skip the pool (0x2aaf2: lea rax,[r13-1] -> jmp 0x2ab4e), exactly what XEMTL_NO_STANDIN_POOL=1 /
     /private/tmp/xemtl-no-standin-pool do, so every client-storage stand-in goes through
     newBufferWithBytesNoCopy: writable memory is imported zero-copy, read-only memory is copied and remembers the
     caller's pointer (_hostPtr) with the read-only flag set (never synced OUT, so no write into read-only memory).
  B. _nvfwd_forward (forwardInvocation: of every XeMTL class) entry jumps to a stub in the zero padding at the end of
     __TEXT (0x132a80; the 422 patch uses 0x132a00-0x132a21). For -didModifyData on an XeMTLTexture the stub calls
     _nvmtl_buffer_sync_in(texture._backBuf, or its parent's) = memcpy(stand-in, caller's bytes) and returns;
     any other selector replays the 6 overwritten bytes and continues into the original forwarder.
Re-sign afterwards (codesign -f -s - <out>). Usage: python3 -I patch_xemtl_didmodify.py <in XeMTLDriver> <out>"""
import struct
import sys

if len(sys.argv) != 3:
    sys.exit(__doc__)
src, dst = sys.argv[1], sys.argv[2]
b = bytearray(open(src, 'rb').read())

# addresses in d7b6dcaa (__TEXT vmaddr 0, fileoff 0: file offset == address)
FWD = 0x84050                 # _nvfwd_forward
FWD_HEAD = bytes.fromhex('554889e54157')            # push rbp; mov rbp,rsp; push r15
SELREF_SELECTOR = 0x1487F8    # selref @selector(selector)        (used at 0x84088)
GOT_MSGSEND = 0x133500        # GOT objc_msgSend                  (used at 0x84092)
STUB_SEL_GETNAME = 0xF5E5E
STUB_STRCMP = 0xF5E88
STUB_OPT_CLASS = 0xF5D3E
STUB_OPT_ISKIND = 0xF5D44
CLASS_XEMTLTEXTURE = 0x14B2E8  # _OBJC_CLASS_$_XeMTLTexture
SYNC_IN = 0x2BF20             # _nvmtl_buffer_sync_in(XeMTLBuffer *)
IVAR_BACKBUF, IVAR_PARENT = 0x290, 0x108
POOL = 0x2AAF2                # initStandin: lea rax,[r13-1]; cmp rax,0xfffff; ja 0x2ab4e
POOL_OLD = bytes.fromhex('498d45ff483dffff0f007750')
POOL_NEW = bytes.fromhex('eb5a9090')                # jmp 0x2ab4e (the newBufferWithBytesNoCopy path)
CAVE = 0x132A80
SYNC_IN_HEAD = bytes.fromhex('554889e54157415641545348')


def rel32(at_next, target):
    return struct.pack('<i', target - at_next)


def assemble(base):
    code = bytearray()
    fix = []                                         # (offset of rel32, label)
    labels = {}

    def emit(x):
        code.extend(x)

    def rip(op, target):                             # op bytes then disp32 to an absolute target
        emit(op)
        emit(rel32(base + len(code) + 4, target))

    def jcc(op, label):
        emit(op)
        fix.append((len(code), label))
        emit(b'\0\0\0\0')

    emit(bytes.fromhex('57 56 52'.replace(' ', '')))  # push rdi; push rsi; push rdx   (rsp now 16-aligned)
    emit(bytes.fromhex('4889d7'))                    # mov rdi, rdx                     (the NSInvocation)
    rip(bytes.fromhex('488b35'), SELREF_SELECTOR)    # mov rsi, [rip+selref selector]
    rip(bytes.fromhex('ff15'), GOT_MSGSEND)          # call [objc_msgSend]              -> SEL
    emit(bytes.fromhex('4889c7'))                    # mov rdi, rax
    rip(b'\xe8', STUB_SEL_GETNAME)                   # call sel_getName
    emit(bytes.fromhex('4889c7'))                    # mov rdi, rax
    emit(bytes.fromhex('488d35'))                    # lea rsi, [rip+name]
    fix.append((len(code), 'name'))
    emit(b'\0\0\0\0')
    rip(b'\xe8', STUB_STRCMP)                        # call strcmp
    emit(bytes.fromhex('85c0'))                      # test eax, eax
    jcc(bytes.fromhex('0f85'), 'orig')               # jne orig
    rip(bytes.fromhex('488d3d'), CLASS_XEMTLTEXTURE)  # lea rdi, [XeMTLTexture class]
    rip(b'\xe8', STUB_OPT_CLASS)                     # call objc_opt_class
    emit(bytes.fromhex('4889c6'))                    # mov rsi, rax
    emit(bytes.fromhex('488b7c2410'))                # mov rdi, [rsp+0x10]              (self)
    rip(b'\xe8', STUB_OPT_ISKIND)                    # call objc_opt_isKindOfClass
    emit(bytes.fromhex('84c0'))                      # test al, al
    jcc(bytes.fromhex('0f84'), 'done')               # je done
    emit(bytes.fromhex('488b7c2410'))                # mov rdi, [rsp+0x10]
    emit(bytes.fromhex('488b87') + struct.pack('<i', IVAR_BACKBUF))   # mov rax, [rdi+_backBuf]
    emit(bytes.fromhex('4885c0'))                    # test rax, rax
    jcc(bytes.fromhex('0f85'), 'have')               # jne have
    emit(bytes.fromhex('488b8f') + struct.pack('<i', IVAR_PARENT))    # mov rcx, [rdi+_parent]
    emit(bytes.fromhex('4885c9'))                    # test rcx, rcx
    jcc(bytes.fromhex('0f84'), 'done')               # je done
    emit(bytes.fromhex('488b81') + struct.pack('<i', IVAR_BACKBUF))   # mov rax, [rcx+_backBuf]
    emit(bytes.fromhex('4885c0'))                    # test rax, rax
    jcc(bytes.fromhex('0f84'), 'done')               # je done
    labels['have'] = len(code)
    emit(bytes.fromhex('4889c7'))                    # mov rdi, rax
    rip(b'\xe8', SYNC_IN)                            # call _nvmtl_buffer_sync_in      (no-op without _hostPtr)
    labels['done'] = len(code)
    emit(bytes.fromhex('5a5e5f'))                    # pop rdx; pop rsi; pop rdi
    emit(b'\xc3')                                    # ret  (void method: nothing to put in the invocation)
    labels['orig'] = len(code)
    emit(bytes.fromhex('5a5e5f'))                    # pop rdx; pop rsi; pop rdi
    emit(FWD_HEAD)                                   # the 6 bytes the entry jump overwrote
    rip(b'\xe9', FWD + len(FWD_HEAD))                # jmp _nvfwd_forward+6
    while len(code) % 8:
        emit(b'\xcc')
    labels['name'] = len(code)
    emit(b'didModifyData\0')
    for off, lab in fix:
        struct.pack_into('<i', code, off, labels[lab] - (off + 4))
    return bytes(code)


def entry_jump():
    return b'\xe9' + rel32(FWD + 5, CAVE) + b'\x90'


if not (b[:4] == bytes.fromhex('cffaedfe') and b[4:8] == bytes.fromhex('07000001') and b[12:16] == bytes.fromhex('08000000')):
    sys.exit('not an x86_64 Mach-O bundle - refusing')
for need in (b'initStandin: %lu-byte client-storage stand-in', b'SPI-STUB -[%s %s]', b'/private/tmp/xemtl-no-standin-pool'):
    if need not in b:
        sys.exit('not the Honor XeMTLDriver this patch was written for (%r missing) - refusing' % need)
if bytes(b[SYNC_IN:SYNC_IN + len(SYNC_IN_HEAD)]) != SYNC_IN_HEAD:
    sys.exit('_nvmtl_buffer_sync_in is not at 0x%x in this binary - refusing' % SYNC_IN)
if bytes(b[0x84088:0x8408f]) != bytes.fromhex('488b3569470c00') or bytes(b[0x84092:0x84098]) != bytes.fromhex('ff1568f40a00'):
    sys.exit('forwarder selref/GOT references differ - refusing')

code = assemble(CAVE)
done = 0
if bytes(b[FWD:FWD + 6]) == entry_jump() and bytes(b[CAVE:CAVE + len(code)]) == code:
    print('B already patched (forwarder -> 0x%x)' % CAVE); done += 1
elif bytes(b[FWD:FWD + 6]) == FWD_HEAD and not any(b[CAVE:CAVE + len(code) + 16]):
    b[CAVE:CAVE + len(code)] = code
    b[FWD:FWD + 6] = entry_jump()
    print('B patched: _nvfwd_forward 0x%x -> stub 0x%x (%d bytes): -[XeMTLTexture didModifyData] = sync stand-in from the caller\'s bytes' % (FWD, CAVE, len(code)))
else:
    sys.exit('forwarder entry or cave 0x%x not as expected - refusing' % CAVE)
if bytes(b[POOL:POOL + 4]) == POOL_NEW and bytes(b[POOL + 4:POOL + len(POOL_OLD)]) == POOL_OLD[4:]:
    print('A already patched (stand-in pool skipped)'); done += 1
elif bytes(b[POOL:POOL + len(POOL_OLD)]) == POOL_OLD:
    b[POOL:POOL + 4] = POOL_NEW
    print('A patched: 0x%x initStandin pool skipped -> newBufferWithBytesNoCopy path (as XEMTL_NO_STANDIN_POOL=1)' % POOL)
else:
    sys.exit('initStandin pool test at 0x%x not as expected - refusing' % POOL)
open(dst, 'wb').write(b)
print('wrote', dst, '- now: codesign -f -s -', dst)
