# tdchurn.py: xg_curthread()'s shadow table under thread churn, modelled on XNU (xnu-12377 osfmk/kern/thread.c:266,
# zalloc.c:3781/6949): the "threads" zone is ZC_SEQUESTER outside the data submap, so its VA is never returned and
# freed thread structs are reused at the same addresses.  A shadow is never removed; it is found again by the next
# XNU thread at the same address.  So shadows = distinct zone slots that ever ran FreeBSD-side code, bounded by the
# zone's peak size (<= thread_max = kern.num_threads), not by the live thread count.
# Usage: taskpolicy -b python3 -I tdchurn.py   (single thread, deterministic, seed fixed; offline, no kernel)
import random
E = 2744; PER = 7 * 4096 // E          # 2744-byte elements, 7-page chunks (10 per chunk, least waste <= 8 pages)
FIB = 0x9E3779B97F4A7C15
def home(k, bits): return ((k * FIB) & (2**64 - 1)) >> (64 - bits)

class Table:                            # the exact xg_curthread() scheme: linear probing, insert-only
    def __init__(s, bits): s.bits, s.n, s.slots, s.t, s.full = bits, 0, 1 << bits, {}, False
    def probes_all(s):                  # probes a lookup of each key takes: 1 + distance from its home slot
        return {k: (slot - home(k, s.bits)) % s.slots + 1 for slot, k in s.t.items()}
    def lookup_or_insert(s, k):
        h = home(k, s.bits)
        for i in range(s.slots):
            v = s.t.get((h + i) % s.slots)
            if v == k: return
            if v is None:
                s.t[(h + i) % s.slots] = k; s.n += 1; return
        s.full = True                   # kernel: panic("xegfx: thread shadow table full")

def run(bits, profile, gpu=0.35, seed=1):
    rnd = random.Random(seed); va = 0xffffff9000000000; free = []; live = []; t = Table(bits); out = []
    def zalloc():
        nonlocal va
        if not free:                    # zone grows: a new chunk at fresh (sequestered) VA, other zones in between
            va += rnd.randrange(1, 64) * 4096
            free.extend(va + j * E for j in range(PER)); va += 7 * 4096
            rnd.shuffle(free)
        j = len(free) - 1 - min(len(free) - 1, int(rnd.expovariate(1 / 16)))   # mostly LIFO (per-CPU magazines)
        free[j], free[-1] = free[-1], free[j]; return free.pop()
    def create():
        a = zalloc(); g = rnd.random() < gpu; live.append((a, g))
        if g: t.lookup_or_insert(a)     # first FreeBSD-side call on the new thread
    def exit_one():
        j = rnd.randrange(len(live)); live[j], live[-1] = live[-1], live[j]; free.append(live.pop()[0])
    for step, (target, churn) in enumerate(profile):
        while len(live) < target: create()
        while len(live) > target: exit_one()
        for _ in range(churn): exit_one(); create()
        if t.full:                      # the kernel would have panicked here
            out.append((step + 1, len(live), t.n, 1.0, 0, 0, 0, True)); return out
        if step % 10 == 9:
            pa = t.probes_all(); p = [pa[a] for a, g in live if g]
            out.append((step + 1, len(live), t.n, t.n / t.slots, sum(p) / len(p),
                        sum(x >= 9 for x in p) / len(p), max(p), t.full))
    return out

# desktop: ~3000 live threads, workqueue churn; a burst to 4500 (benchmark), back; a heavy burst to 6000 (build)
desk = [(3000, 60)] * 100 + [(4500, 120)] * 40 + [(3000, 60)] * 100 + [(6000, 150)] * 40 + [(3000, 60)] * 100
for bits in (12, 16):
    print(f"--- table {1 << bits} slots (core17/core18: 4096; core18b: 65536) ---")
    print(" step  live shadows  load  probes/live-gpu-thread  share>=9  max  full")
    for r in run(bits, desk):
        if r[7]:
            print(f"{r[0]:5} {r[1]:5} {r[2]:7}  1.00  table full: kernel panic \"xegfx: thread shadow table full\""); break
        if r[0] % 20 == 0:
            print(f"{r[0]:5} {r[1]:5} {r[2]:7} {r[3]:5.2f} {r[4]:10.2f} {r[5]:13.4f} {r[6]:5}  {'FULL->panic' if r[7] else ''}")
        if r[7]: break
# worst case for core18b: the zone at thread_max (40960 here) once, every slot touched
w = run(16, [(40960, 0)] * 10 + [(3000, 2000)] * 30, gpu=1.0)[-1]
print(f"worst case 65536 slots, zone filled to thread_max 40960 once: shadows {w[2]}, load {w[3]:.2f}, "
      f"probes {w[4]:.2f}, share>=9 {w[5]:.4f}, max {w[6]}, full {w[7]}")
