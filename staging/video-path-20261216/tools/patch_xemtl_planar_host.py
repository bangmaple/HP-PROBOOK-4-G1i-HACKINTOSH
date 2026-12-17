#!/usr/bin/env python3 -I
"""Let multi-plane IOSurfaces (NV12 / P010 video frames) use XeMTL's host-import GPU copy.

nvmtl_surface_host_xfer (file offset 0x300c0 in XeMTLDriver 11f3e8b3) refuses every surface with more than one plane:
    0x301a7  call  _IOSurfaceGetPlaneCount
    0x301ac  cmp   rax, 1
    0x301b0  ja    0x302e7            ; -> return -1 -> staged copy (new staging BO + mmap + memcpy + submit per plane per frame)
The patch replaces that `ja` with a 6-byte NOP. The rest of the function already works per plane: the import covers the
whole surface (cached per IOSurface ID by nvmtl_vk_surface_host_get), and the copy offset is
IOSurfaceGetBaseAddressOfPlane(plane) - IOSurfaceGetBaseAddress, checked against the import size by
nvmtl_vk_image_xfer_host. Any refusal there (import not possible, bounds) still falls back to the staged copy.

usage: patch_xemtl_planar_host.py IN OUT   (OUT must then be ad-hoc signed: codesign -f -s - OUT)
       patch_xemtl_planar_host.py --check FILE   -> prints base / patched / unknown
"""
import sys

OFF = 0x301A7
ORIG = bytes.fromhex("e88c580c00" "4883f801" "0f8731010000")   # call PlaneCount; cmp rax,1; ja +0x131
NEW = bytes.fromhex("e88c580c00" "4883f801" "660f1f440000")    # call PlaneCount; cmp rax,1; nop6
# anchors either side, so a different build is refused instead of mis-patched
PRE = (0x30193, bytes.fromhex("e8"))            # call _nvmtl_vk_surface_host_on
POST = (0x301B6, bytes.fromhex("488bbbc8000000"))  # mov rdi, [rbx+0xc8]  (the surface, for IOSurfaceGetBaseAddress)


def state(b):
    cur = b[OFF:OFF + len(ORIG)]
    if b[PRE[0]:PRE[0] + len(PRE[1])] != PRE[1] or b[POST[0]:POST[0] + len(POST[1])] != POST[1]:
        return "unknown"
    return "base" if cur == ORIG else "patched" if cur == NEW else "unknown"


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
        print(f"refused: {a[0]} is '{st}' at 0x{OFF:x}, not the expected unpatched code")
        return 1
    b[OFF:OFF + len(NEW)] = NEW
    assert state(b) == "patched"
    open(a[1], "wb").write(b)
    print(f"patched 0x{OFF + 9:x}: ja -> nop (multi-plane surfaces may use the host-import copy)")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
