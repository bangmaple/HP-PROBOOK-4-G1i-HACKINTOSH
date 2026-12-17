#!/usr/bin/env python3 -I
"""Make XeMTL's host-import surface upload (surface-in) asynchronous, like its staged async upload already is.

Measured problem (WindowServer samples while a video plays and a page scrolls, capture-20261216-200117):
the WindowServer main thread spends ~11 % of its time in -[XeMTLTexture nvmtlSurfaceIn] -> nvmtl_surface_host_xfer
-> nvmtl_vk_image_xfer_host -> nvmtl_vk_submit_wait_at -> drmSyncobjWait: one GPU copy per video plane per frame,
submitted and then WAITED for on the compositor thread. The wait queues behind everything else on the single GPU
ring (Chrome's raster/composite work, WindowServer's previous frame), so under load one wait can take tens to
hundreds of ms and WindowServer misses vblanks.

The base binary already contains the machinery for an asynchronous upload:
  nvmtl_asyncup_submit_cb(img, cmdbuf, who) (0xb1560): copies the command buffer into a heap handle, submits it
  without waiting and stores the handle in img->up_token. Every consumer of the image (the next upload, readback,
  surface-out, migration, nvmtl_vk_image_destroy) finishes that handle first (nvmtl_vk_image_upload_barrier /
  inlined), and -[XeMTLTexture dealloc] destroys the image before it puts the host import. It is the same
  handle the staged async upload uses (XEMTL_ASYNC_SURFACE_UPLOAD, on in WindowServer through nvrm610.conf).
  The function is present but has no caller in 11f3e8b3.

Patch (on top of c666a7c5 = 11f3e8b3 + planar host-xfer):
 1. 0xb10bc (in nvmtl_vk_image_xfer_host, the 32 bytes that pick the label and call nvmtl_vk_submit_wait_at):
    jmp to a cave at 0x132c00 (zero padding at the end of __TEXT; earlier patches use 0x132a00 and 0x132a80).
    Cave: for to_image (surface-in) and when the process's async-surface-upload switch is on, call
    nvmtl_asyncup_submit_cb(img, &cmdbuf, "surface upload (host)"); otherwise the original synchronous
    nvmtl_vk_submit_wait_at. Both return to 0xb10dc (rc check, g_vk_host_in counter). The switch is the
    driver's own _nvmtl_async_surface_upload.on (0x15ba24), evaluated exactly as the driver does when it is
    still -1: XEMTL_ASYNC_SURFACE_UPLOAD set -> first char '1'; unset -> on unless getprogname() is WindowServer.
    So XEMTL_ASYNC_SURFACE_UPLOAD=0 (env or /Library/GPUBundles/xemtl/nvrm610.conf) restores the old sync upload.
    Readbacks (surface-out, to_image 0) are unchanged and stay synchronous.
 2. 0xb0efd: the post-copy image barrier's dstStageMask FRAGMENT_SHADER (0x80) -> ALL_COMMANDS (0x10000),
    so compute and vertex sampling of the image are also ordered after the now asynchronous copy.

usage: patch_xemtl_async_hostin.py IN OUT   (then: codesign -f -s - OUT, file named XeMTLDriver)
       patch_xemtl_async_hostin.py --check FILE   -> base / patched / unknown
"""
import struct
import sys

SITE, SITE_END = 0xB10BC, 0xB10DC
SITE_ORIG = bytes.fromhex("85db488d055cf70500488d353ff70500480f44f0488dbd58d9ffffe81444fcff")
BAR = 0xB0EFD
BAR_ORIG, BAR_NEW = bytes.fromhex("ba80000000"), bytes.fromhex("ba00000100")
CAVE, CAVE_MAX = 0x132C00, 0x200
# anchors: the planar patch (c666a7c5), the helper's first bytes and the strings / variable the cave uses
ANCHORS = [
    (0x301A7, bytes.fromhex("e88c580c004883f801660f1f440000")),   # planar host-xfer patch present
    (0xB1560, bytes.fromhex("554889e541574156415541545350")),   # nvmtl_asyncup_submit_cb prologue
    (0xB1577, bytes.fromhex("bf01000000be10490000")),             #   calloc(1, 0x4910)
    (0x754F0, bytes.fromhex("554889e5")),                         # nvmtl_vk_submit_wait_at
    (0x121064, b"XEMTL_ASYNC_SURFACE_UPLOAD\0"),
    (0x109390, b"WindowServer\0"),
    (0x11080B, b"surface upload (host)\0"),
    (0x110821, b"surface readback (host)\0"),
    (0x30346, bytes.fromhex("8b05d8b61200")),                     # mov eax,[_nvmtl_async_surface_upload.on]
    (0xB10DC, bytes.fromhex("4189c485c00f8586fbffff")),           # return point: mov r12d,eax; test; jne
]
F_ON = 0x15BA24
F_GETENV, F_GETPROGNAME, F_STRCMP = 0xF5C24, 0xF5C3C, 0xF5E88
F_ASYNC, F_WAIT = 0xB1560, 0x754F0
S_KNOB, S_WS, S_IN, S_OUT = 0x121064, 0x109390, 0x11080B, 0x110821
RET = SITE_END


def cave_code():
    """Hand-encoded x86-64 with label fix-ups (two passes). Returns bytes placed at CAVE."""
    prog = []  # (kind, args)

    def e(b):
        prog.append(("raw", b))

    def rip(op, target):    # op bytes followed by disp32 relative to the end of the instruction
        prog.append(("rip", op, target))

    def rel(op, target):    # call/jmp rel32 to an absolute address or a label
        prog.append(("rel", op, target))

    def jcc8(op, label):
        prog.append(("j8", op, label))

    def label(n):
        prog.append(("label", n))

    e(b"\x85\xdb")                    # test ebx,ebx            (to_image?)
    jcc8(0x74, "sync")                # jz sync
    rip(b"\x8b\x05", F_ON)            # mov eax,[on]
    e(b"\x85\xc0")                    # test eax,eax
    jcc8(0x79, "have")                # jns have
    rip(b"\x48\x8d\x3d", S_KNOB)      # lea rdi,"XEMTL_ASYNC_SURFACE_UPLOAD"
    rel(b"\xe8", F_GETENV)            # call getenv
    e(b"\x48\x85\xc0")                # test rax,rax
    jcc8(0x74, "prog")                # jz prog
    e(b"\x80\x38\x31")                # cmp byte [rax],'1'
    e(b"\x0f\x94\xc0")                # sete al
    jcc8(0xEB, "store")               # jmp store
    label("prog")
    rel(b"\xe8", F_GETPROGNAME)       # call getprogname
    e(b"\x48\x85\xc0")                # test rax,rax
    jcc8(0x74, "one")                 # jz one (no name: not WindowServer)
    e(b"\x48\x89\xc7")                # mov rdi,rax
    rip(b"\x48\x8d\x35", S_WS)        # lea rsi,"WindowServer"
    rel(b"\xe8", F_STRCMP)            # call strcmp
    e(b"\x85\xc0")                    # test eax,eax
    e(b"\x0f\x95\xc0")                # setne al
    jcc8(0xEB, "store")
    label("one")
    e(b"\xb0\x01")                    # mov al,1
    label("store")
    e(b"\x0f\xb6\xc0")                # movzx eax,al
    rip(b"\x89\x05", F_ON)            # mov [on],eax
    label("have")
    e(b"\x85\xc0")                    # test eax,eax
    jcc8(0x74, "sync")                # jz sync
    e(b"\x48\x8b\xbd\xa8\xfc\xff\xff")  # mov rdi,[rbp-0x358]   img
    e(b"\x48\x8d\xb5\x58\xd9\xff\xff")  # lea rsi,[rbp-0x26a8]  cmdbuf
    rip(b"\x48\x8d\x15", S_IN)        # lea rdx,"surface upload (host)"
    rel(b"\xe8", F_ASYNC)             # call nvmtl_asyncup_submit_cb
    rel(b"\xe9", RET)                 # jmp back
    label("sync")                     # the original 32 bytes, re-encoded
    e(b"\x85\xdb")                    # test ebx,ebx
    rip(b"\x48\x8d\x05", S_OUT)       # lea rax,"surface readback (host)"
    rip(b"\x48\x8d\x35", S_IN)        # lea rsi,"surface upload (host)"
    e(b"\x48\x0f\x44\xf0")            # cmove rsi,rax
    e(b"\x48\x8d\xbd\x58\xd9\xff\xff")  # lea rdi,[rbp-0x26a8]
    rel(b"\xe8", F_WAIT)              # call nvmtl_vk_submit_wait_at
    rel(b"\xe9", RET)                 # jmp back

    def size(it):
        k = it[0]
        return len(it[1]) if k == "raw" else len(it[1]) + 4 if k in ("rip", "rel") else 2 if k == "j8" else 0

    labels, pc = {}, CAVE
    for it in prog:
        if it[0] == "label":
            labels[it[1]] = pc
        pc += size(it)
    out, pc = bytearray(), CAVE
    for it in prog:
        k, n = it[0], size(it)
        if k == "raw":
            out += it[1]
        elif k in ("rip", "rel"):
            tgt = labels[it[2]] if isinstance(it[2], str) else it[2]
            out += it[1] + struct.pack("<i", tgt - (pc + n))
        elif k == "j8":
            d = labels[it[2]] - (pc + 2)
            assert -128 <= d <= 127, it
            out += bytes([it[1]]) + struct.pack("<b", d)
        pc += n
    return bytes(out)


def site_code():
    j = b"\xe9" + struct.pack("<i", CAVE - (SITE + 5))
    return j + b"\xcc" * (SITE_END - SITE - len(j))   # never reached


def state(b):
    if any(b[o:o + len(v)] != v for o, v in ANCHORS):
        return "unknown"
    cave = cave_code()
    if b[SITE:SITE_END] == SITE_ORIG and b[BAR:BAR + 5] == BAR_ORIG and b[CAVE:CAVE + CAVE_MAX] == bytes(CAVE_MAX):
        return "base"
    if b[SITE:SITE_END] == site_code() and b[BAR:BAR + 5] == BAR_NEW and b[CAVE:CAVE + len(cave)] == cave \
            and b[CAVE + len(cave):CAVE + CAVE_MAX] == bytes(CAVE_MAX - len(cave)):
        return "patched"
    return "unknown"


def main(a):
    if len(a) == 2 and a[0] == "--check":
        print(state(open(a[1], "rb").read()))
        return 0
    if len(a) == 2 and a[0] == "--dump-cave":
        open(a[1], "wb").write(cave_code())
        return 0
    if len(a) != 2:
        print(__doc__)
        return 2
    b = bytearray(open(a[0], "rb").read())
    st = state(b)
    if st != "base":
        print(f"refused: {a[0]} is '{st}', not c666a7c5's unpatched code")
        return 1
    cave = cave_code()
    assert len(cave) <= CAVE_MAX
    b[CAVE:CAVE + len(cave)] = cave
    b[SITE:SITE_END] = site_code()
    b[BAR:BAR + 5] = BAR_NEW
    assert state(b) == "patched"
    open(a[1], "wb").write(b)
    print(f"patched: xfer_host 0x{SITE:x} -> cave 0x{CAVE:x} ({len(cave)} bytes, async surface-in), barrier 0x{BAR:x} -> ALL_COMMANDS")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
