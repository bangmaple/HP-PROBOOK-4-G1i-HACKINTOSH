#!/usr/bin/env python3 -I
"""Report a command buffer "scheduled" only after its part reached the kernel (XeMTL 601ea68b).

Base: 601ea68b (installed XeMTLDriver, gpu-perf-20261216). gpu-kernel-core15-20261219, issue 1.

-[XeMTLCommandBuffer(EventSubmission) nvmtlAdvancePart] (0x73e..) runs on the execution worker or, for flushed
IOSurface writers, on the committing thread. For a part that is not a group-submit-ahead part it does:
    0x74187  [self nvmtlMarkScheduled]           <- waitUntilScheduled / scheduled handlers released HERE
    ...      prepare copies, buffer sync-in, xres declare
    0x74317  nvmtl_vk_submit_wait_at(part)       = nvmtl_vk_submit_begin_at (vkQueueSubmit -> execbuffer ioctl)
                                                   + nvmtl_vk_submit_finish (vkWaitForFences, retire)
So a thread blocked in -waitUntilScheduled can wake, hand the IOSurface to another process, and that process can
submit its read BEFORE this part's execbuffer exists. The kernel's IOSurface fence (xg_surf_sync, published in the
producer's execbuffer) cannot order a read against a write that has not been submitted yet -> the consumer reads the
old pixels (hostrace with /private/tmp/xemtl-sync-app-surf hidden: 14 stale / 20000 on core14).

The group-submit-ahead path has the same order: nvmtl_gsub_ahead_pass_ex marks the buffer scheduled at 0xbf611
(selector in [rbp-0x2a0], loaded at 0xbeadb from the same selref) and calls nvmtl_vk_submit_begin_at at 0xbf6a3.
Proof that this is the stale-read mechanism (ebspy.dylib counts the producer's execbuffer ioctls): every stale read in
8000 iterations fell on an iteration where waitUntilScheduled returned before the producer had BEGUN any execbuffer.

Fix (Metal's contract: scheduled = handed to the GPU):
  site A 0x74187 (20 bytes): the early [self nvmtlMarkScheduled] in nvmtlAdvancePart -> NOPs.
  site B 0x74317 call nvmtl_vk_submit_wait_at -> call caveB = the same function with [self nvmtlMarkScheduled]
          between begin_at (submitted) and finish (fence wait). self = the caller's [rbp-0x278] (as at 0x7418e).
  site C 0xbf611 (20 bytes): the early mark in nvmtl_gsub_ahead_pass_ex -> NOPs; 0xbf6a3 call begin_at -> call caveC
          = begin_at, then [cb nvmtlMarkScheduled] with cb = [rbp-0x218], sel = [rbp-0x2a0] (the original operands).
  Unchanged: empty parts (0x74e6b) and completion (nvmtlFinishExecution 0x73087) still mark scheduled, so a path not
  covered here reports scheduled at completion (slower, never early). nvmtlMarkScheduled is idempotent (+0x23c8).
Cave space: __TEXT slack 0x1329f8-0x133000 (r-x, zero); 601ea68b uses 0x132c00, the withdrawn vramtag patch 0x132d00;
this patch uses 0x132e00.
usage: patch_xemtl_sched_after_submit.py IN OUT  (then codesign -f -s - OUT) | --check FILE
"""
import struct
import sys

SITE_A, SITE_A_ORIG = 0x74187, bytes.fromhex("488b351a450d00488bbd88fdffffff1565f30b00")
SITE_B, SITE_B_ORIG = 0x74317, bytes.fromhex("e8d4110000")      # call 0x754f0 nvmtl_vk_submit_wait_at
SITE_C, SITE_C_ORIG = 0xBF611, bytes.fromhex("488bbde8fdffff488bb560fdffffff15db3e0700")
SITE_D, SITE_D_ORIG = 0xBF6A3, bytes.fromhex("e848befeff")      # call 0xab4f0 nvmtl_vk_submit_begin_at
SELREF_MARK = 0x1486A8      # selref "nvmtlMarkScheduled" (0x74187: 0x7418e + 0xd451a)
GOT_MSGSEND = 0x133500      # objc_msgSend pointer (0x74195: 0x7419b + 0xbf365)
BEGIN_AT, FINISH, CHKSTK = 0xAB4F0, 0xABE20, 0xF5A9E
CAVE_C, CAVE_B, CAVE_END = 0x132E00, 0x132E40, 0x132F00
ANCHORS = [
    (0x754F0, bytes.fromhex("554889e5b830260000e8a0050800")),   # submit_wait_at prologue (chkstk 0x2630)
    (0x75519, bytes.fromhex("e8d25f0300")),                     # call begin_at
    (0x75529, bytes.fromhex("e8f2680300")),                     # call finish
    (0x741F8, bytes.fromhex("4883bbc022000000")),               # cmpq $0,0x22c0(%rbx): group-submit part
    (0x74202, bytes.fromhex("4889dfe8")),                       # mov rdi,rbx; call nvmtl_gsub_finish
    (0x7431C, bytes.fromhex("488bbd88fdffff")),                 # mov rdi,[rbp-0x278] (self) after the submit
    (0x72D9B, bytes.fromhex("80bfcb23000000")),                 # nvmtlMarkScheduled: cmpb $0,0x23cb(%rdi)
    (0x72DC4, bytes.fromhex("80bbc823000000")),                 # ... cmpb $0,0x23c8(%rbx) (idempotent)
    (0x132C00, bytes.fromhex("85db7471")),                      # 601ea68b async cave present
    (0xBEAD4, bytes.fromhex("488b05cd9b0800488985 60fdffff".replace(" ", ""))),  # [rbp-0x2a0] = selref MarkScheduled
    (0xBF6A8, bytes.fromhex("4189c6")),                         # mov r14d,eax after begin_at
]


def rel32(src_next, dst):
    return struct.pack("<i", dst - src_next)


def cave_c():
    c = bytearray()
    c += bytes.fromhex("4883ec08")                               # sub rsp,8      (entered by call: re-align)
    pc = CAVE_C + len(c); c += b"\xe8" + rel32(pc + 5, BEGIN_AT)  # call nvmtl_vk_submit_begin_at (args untouched)
    c += bytes.fromhex("890424")                                 # mov [rsp],eax
    c += bytes.fromhex("488bbde8fdffff")                         # mov rdi,[rbp-0x218]  cb (caller's frame)
    c += bytes.fromhex("488bb560fdffff")                         # mov rsi,[rbp-0x2a0]  sel nvmtlMarkScheduled
    pc = CAVE_C + len(c); c += bytes.fromhex("ff15") + rel32(pc + 6, GOT_MSGSEND)     # call [objc_msgSend]
    c += bytes.fromhex("8b0424")                                 # mov eax,[rsp]
    c += bytes.fromhex("4883c408c3")                             # add rsp,8; ret
    assert CAVE_C + len(c) <= CAVE_B
    return bytes(c)


def cave_b():
    c = bytearray()
    c += bytes.fromhex("554889e5")                               # push rbp; mov rbp,rsp
    c += bytes.fromhex("534154")                                 # push rbx; push r12   (rsp 16-aligned)
    c += bytes.fromhex("b830260000")                             # mov eax,0x2630
    pc = CAVE_B + len(c); c += b"\xe8" + rel32(pc + 5, CHKSTK)   # call ____chkstk_darwin (probe the big frame)
    c += bytes.fromhex("4829c4")                                 # sub rsp,rax          (0x2630: stays aligned)
    c += bytes.fromhex("488b5d00")                               # mov rbx,[rbp]        caller's frame
    c += bytes.fromhex("488b9b88fdffff")                         # mov rbx,[rbx-0x278]  self
    c += bytes.fromhex("4889f2")                                 # mov rdx,rsi          (name, as the original)
    c += bytes.fromhex("4889e6")                                 # mov rsi,rsp          submission state
    pc = CAVE_B + len(c); c += b"\xe8" + rel32(pc + 5, BEGIN_AT)  # call nvmtl_vk_submit_begin_at (rdi = part)
    c += bytes.fromhex("4189c4")                                 # mov r12d,eax
    c += bytes.fromhex("4889df")                                 # mov rdi,rbx
    pc = CAVE_B + len(c); c += bytes.fromhex("488b35") + rel32(pc + 7, SELREF_MARK)
    pc = CAVE_B + len(c); c += bytes.fromhex("ff15") + rel32(pc + 6, GOT_MSGSEND)     # [self nvmtlMarkScheduled]
    c += bytes.fromhex("4489e0")                                 # mov eax,r12d
    c += bytes.fromhex("4585e4")                                 # test r12d,r12d
    c += b"\x75\x00"; jne_at = len(c) - 1                        # jne out (begin failed: its code)
    c += bytes.fromhex("4889e7")                                 # mov rdi,rsp
    pc = CAVE_B + len(c); c += b"\xe8" + rel32(pc + 5, FINISH)   # call nvmtl_vk_submit_finish
    c[jne_at] = len(c) - (jne_at + 1)
    c += bytes.fromhex("488d65f0")                               # lea rsp,[rbp-0x10]
    c += bytes.fromhex("415c5b5dc3")                             # pop r12; pop rbx; pop rbp; ret
    assert CAVE_B + len(c) <= CAVE_END
    return bytes(c)


def sites():
    a = b"\x90" * 20
    b = b"\xe8" + rel32(SITE_B + 5, CAVE_B)
    c = b"\x90" * 20
    d = b"\xe8" + rel32(SITE_D + 5, CAVE_C)
    return a, b, c, d


SITES = [(SITE_A, SITE_A_ORIG), (SITE_B, SITE_B_ORIG), (SITE_C, SITE_C_ORIG), (SITE_D, SITE_D_ORIG)]


def state(d):
    if any(d[o:o + len(v)] != v for o, v in ANCHORS):
        return "unknown"
    new = sites()
    cc, cb = cave_c(), cave_b()
    if all(d[o:o + len(n)] == n for (o, _), n in zip(SITES, new)) and d[CAVE_C:CAVE_C + len(cc)] == cc \
            and d[CAVE_B:CAVE_B + len(cb)] == cb:
        return "patched"
    if all(d[o:o + len(v)] == v for o, v in SITES) and not any(d[CAVE_C:CAVE_END]):
        return "base"
    return "unknown"


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--check":
        print(state(open(sys.argv[2], "rb").read()))
        return 0
    if len(sys.argv) != 3:
        print(__doc__.strip().splitlines()[-1])
        return 2
    d = bytearray(open(sys.argv[1], "rb").read())
    st = state(d)
    if st != "base":
        print("input is %s, expected unpatched 601ea68b" % st)
        return 1
    for (o, _), n in zip(SITES, sites()):
        d[o:o + len(n)] = n
    cc, cb = cave_c(), cave_b()
    d[CAVE_C:CAVE_C + len(cc)] = cc
    d[CAVE_B:CAVE_B + len(cb)] = cb
    assert state(d) == "patched"
    open(sys.argv[2], "wb").write(d)
    print("patched: caveC %d bytes, caveB %d bytes" % (len(cc), len(cb)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
