#!/usr/bin/env python3 -I
"""Publish the family-VRAM tag only after the surface-in copy has landed (fix for the stale-rectangle flicker).

Base: 601ea68b (c666a7c5 + async host-import surface-in, gpu-perf-20261216).

-[XeMTLTexture nvmtlSurfaceIn] (0x2f7d0) copies the IOSurface's pages into the texture's image and then, for a
texture that lives in the surface's family VRAM (r->_vramOn, byte at r+0x1c8; one VRAM buffer per IOSurface shared
by every process), publishes the IOSurface property NVMTLVramAt = {seed} (nvmtl_vram_tag_set @0x2fb69). Every other
process that reads that tag skips its own upload and uses the VRAM as it is. Since 601ea68b the copy is only
SUBMITTED (nvmtl_asyncup_submit_cb, handle in img->up_token); the tag goes out while the copy is in flight and
nothing orders the copy against the other process's GPU work -> it samples (or draws over) the old pixels.

Fix: on the success path, before IOSurfaceUnlock (0x2fb0c), if r->_vramOn, finish the pending upload
(nvmtl_vk_image_upload_barrier(&r->_i) @0xadd00, the driver's own consumer guard). Private images (video planes,
multi-plane surfaces, the 601ea68b target) stay asynchronous; family-VRAM surfaces get c666a7c5's ordering back
(copy complete while the surface is still read-locked, then the tag).

Sites: 0x2fc18 jne 0x2fb0c (no frame dump) and 0x2fc61 jmp 0x2fb0c (after the frame dump) -> cave 0x132d00.
usage: patch_xemtl_vramtag_order.py IN OUT  (then codesign -f -s - OUT) | --check FILE
"""
import struct
import sys

UNLOCK, BARRIER, CAVE, CAVE_MAX = 0x2FB0C, 0xADD00, 0x132D00, 0x40
S1, S1_ORIG = 0x2FC18, bytes.fromhex("0f85eefeffff")   # jne 0x2fb0c
S2, S2_ORIG = 0x2FC61, bytes.fromhex("e9a6feffff")     # jmp 0x2fb0c
ANCHORS = [
    (0x2FB4F, bytes.fromhex("80bbc801000000")),           # cmp byte [rbx+0x1c8],0  (r->_vramOn before the tag)
    (0x2FB66, bytes.fromhex("8b55ace812150000")),         # mov edx,[rbp-0x54]; call nvmtl_vram_tag_set
    (0x2FAEE, bytes.fromhex("488d7308")),                 # lea rsi,[rbx+0x8]  (&r->_i)
    (0x2FB0C, bytes.fromhex("488bbbc8000000be0100000031d2e8")),  # IOSurfaceUnlock(surf, 1, NULL)
    (0x2FC0F, bytes.fromhex("b0018945a8837b3c04")),
    (0xADD00, bytes.fromhex("554889e5415741565350")),     # nvmtl_vk_image_upload_barrier prologue
    (0xADD21, bytes.fromhex("498b5e6849c7466800000000")),  # take img->up_token (+0x68)
    (0xB10BC, bytes.fromhex("e9")),                       # 601ea68b async host-in jump present
]


def cave_code():
    c = bytearray()
    c += bytes.fromhex("80bbc801000000")                  # cmp byte [rbx+0x1c8],0   r->_vramOn
    c += bytes.fromhex("7409")                            # je  +9 -> the jmp to unlock
    c += bytes.fromhex("488d7b08")                        # lea rdi,[rbx+0x8]        &r->_i
    pc = CAVE + len(c)
    c += b"\xe8" + struct.pack("<i", BARRIER - (pc + 5))  # call nvmtl_vk_image_upload_barrier
    pc = CAVE + len(c)
    c += b"\xe9" + struct.pack("<i", UNLOCK - (pc + 5))   # jmp 0x2fb0c (IOSurfaceUnlock)
    assert len(c) == 23 and c[9 + 9] == 0xE9   # je lands on the jmp
    return bytes(c)


def sites():
    s1 = b"\x0f\x85" + struct.pack("<i", CAVE - (S1 + 6))
    s2 = b"\xe9" + struct.pack("<i", CAVE - (S2 + 5))
    return s1, s2


def state(b):
    if any(b[o:o + len(v)] != v for o, v in ANCHORS):
        return "unknown"
    cave, (s1, s2) = cave_code(), sites()
    if b[S1:S1 + 6] == S1_ORIG and b[S2:S2 + 5] == S2_ORIG and b[CAVE:CAVE + CAVE_MAX] == bytes(CAVE_MAX):
        return "base"
    if b[S1:S1 + 6] == s1 and b[S2:S2 + 5] == s2 and b[CAVE:CAVE + len(cave)] == cave \
            and b[CAVE + len(cave):CAVE + CAVE_MAX] == bytes(CAVE_MAX - len(cave)):
        return "patched"
    return "unknown"


def main(a):
    if len(a) == 2 and a[0] == "--check":
        print(state(open(a[1], "rb").read()))
        return 0
    if len(a) != 2:
        print(__doc__)
        return 2
    b = bytearray(open(a[0], "rb").read())
    st = state(b)
    if st != "base":
        print(f"refused: {a[0]} is '{st}', not 601ea68b's code")
        return 1
    cave = cave_code()
    b[CAVE:CAVE + len(cave)] = cave
    s1, s2 = sites()
    b[S1:S1 + 6], b[S2:S2 + 5] = s1, s2
    open(a[1], "wb").write(b)
    print(f"patched: surface-in success path -> cave 0x{CAVE:x} ({len(cave)} bytes): finish the upload before unlock+tag when _vramOn")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
