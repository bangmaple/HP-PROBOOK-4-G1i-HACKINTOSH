#!/usr/bin/env python3 -I
"""tlclass.py <timeline.txt>...: summarise debug.nvaccel_iop_xe_tl and say where each slow frame's time went.

Rows are oldest first. A row's gap is its queue time minus the previous row's, so the time of a slow gap is spent in the
PREVIOUS row: its pop->mark (GPU composite), arm->latch (vblank wait) or sig->next (WindowServer had no frame ready).
Classes for gaps 20-100 ms:
  ws-late    previous sig->next > 8 ms: WindowServer submitted late after our completion (its side, not the flip path)
  composite  previous pop->mark > 8 ms: the frame's GPU composite finished late
  vblank     neither: the frame just missed a vblank (the only class two frames in flight can remove)
Early-signalled rows (e=1, X11) have a long sig->next by design, so compare runs with the same X11 state.
"""
import sys, statistics as st

def run(path):
    L = [l.split() for l in open(path).read().splitlines()[1:] if l.strip()]
    R = [list(map(int, r[:7])) + r[7:] for r in L if len(r) >= 10]
    A = [r for r in R if 0 <= r[0] < 100000]
    print("==", path)
    for i, n in [(0, "gap"), (2, "pop->mark"), (3, "mark->arm"), (4, "arm->latch"), (6, "sig->next")]:
        v = sorted(r[i] for r in A if r[i] >= 0)
        if v:
            print("  %-10s med %6d p90 %6d max %6d us (n=%d)" % (n, st.median(v), v[int(len(v) * .9)], v[-1], len(v)))
    cnt = {"ws-late": 0, "composite": 0, "vblank": 0}
    lost = dict.fromkeys(cnt, 0)
    for i in range(1, len(R)):
        g = R[i][0]
        if not 20000 < g < 100000:
            continue
        p = R[i - 1]
        k = "ws-late" if p[6] > 8000 else "composite" if p[2] > 8000 else "vblank"
        cnt[k] += 1
        lost[k] += g - 16667
    print("  gaps 20-100 ms: %d of %d; early-signalled %d" % (sum(cnt.values()), len(A), sum(1 for r in A if r[8] == "1")))
    for k in cnt:
        print("  %-10s %3d frames, %5d ms lost" % (k, cnt[k], lost[k] // 1000))

if __name__ == "__main__":
    for p in sys.argv[1:]:
        run(p)
