#!/usr/bin/env python3
"""analyze.py <capture dir>: what happened first, how long the clamp lasted, what changed near its end."""
import csv, re, sys, os, statistics as st
d = sys.argv[1]; R = list(csv.DictReader(open(os.path.join(d, "samples.csv"))))
def num(v, base=10):
    try: return int(v, 16) if base == 16 else float(v)
    except (TypeError, ValueError): return None
def med(v): v = [x for x in v if x is not None and x >= 0]; return "%.0f" % st.median(v) if v else "n/a"
for r in R:
    r["t"] = float(r["ms"]); r["g"] = num(r["gt_act"]); r["c"] = num(r["cpu_mhz"]); r["n"] = num(r["ac_notifies"])
    r["L"] = num(r.get("lim64F"), 16); r["T"] = num(r.get("therm1B1"), 16)
    r["ph"] = None if r["L"] is None else bool(r["L"] & 1) or bool((r["T"] or 0) & 4)
FLOOR = 150
raw = [i for i in range(1, len(R)) if (R[i]["n"] or 0) > (R[i-1]["n"] or 0) >= 0]
ev = []   # notifies within 5 s of a change belong to it: the EC repeats the AC notify about 2.6 s after a replug
for i in raw:
    if not ev or R[i]["t"] - R[ev[-1]]["t"] > 5000: ev.append(i)
low = [r for r in R if r["g"] is not None and 0 < r["g"] <= FLOOR]
print("samples %d, late max %.1f ms, AC notifies seen: %d, GPU at <=%d MHz: %d samples" % (len(R), max(float(r["late_ms"]) for r in R), len(raw), FLOOR, len(low)))
tmp = [105 - ((r["T"] >> 16) & 0x7F) for r in R if r["T"]]
if tmp: print("package temperature %d-%d C%s" % (min(tmp), max(tmp), "  ** TOO HOT: thermal throttling hides the effect, repeat when cooler **" if max(tmp) >= 95 else ""))
if not ev:
    pk = max([r["g"] or 0 for r in R]); print("No charger change in this run. GPU median %s MHz, max %.0f; PROCHOT# samples %d; package %s W" % (
        med([r["g"] for r in R]), pk, sum(1 for r in R if r["ph"]), med([num(r.get("pkg_w")) for r in R])))
for k, i in enumerate(ev):
    T = R[i]["t"]; win = [r for r in R if T - 1000 <= r["t"] <= T + 6000]
    fl = [r for r in win if r["g"] is not None and 0 < r["g"] <= FLOOR]
    print("\n== AC change %d, notify seen %s (stamp up to one sample late)" % (k + 1, R[i]["time"]))
    for j in raw:
        if j != i and 0 < R[j]["t"] - T <= 5000: print("another AC notify at %+.0f ms" % (R[j]["t"] - T))
    ph = [r["t"] - T for r in win if r["ph"]]
    if ph: print("PROCHOT# seen: first %+.0f ms, last %+.0f ms, %d samples" % (ph[0], ph[-1], len(ph)))
    else: print("PROCHOT# not seen by this sampler (see recorder.txt)")
    # the clamp = the longest run of floor samples, a gap of up to 250 ms allowed
    runs = []
    for r in fl:
        if runs and r["t"] - runs[-1][-1]["t"] <= 250: runs[-1].append(r)
        else: runs.append([r])
    runs = [x for x in runs if x[-1]["t"] - x[0]["t"] >= 300]
    if not runs: print("No GPU clamp of 300 ms or more in this window."); continue
    x = max(runs, key=lambda q: q[-1]["t"] - q[0]["t"]); a, b = x[0]["t"], x[-1]["t"]
    prev = [r for r in win if r["t"] < a and (r["g"] or 0) > FLOOR]; nxt = [r for r in win if r["t"] > b and (r["g"] or 0) > FLOOR]
    print("GPU floor: %+.0f to %+.0f ms (%.0f ms long); last normal sample %s ms; first above floor %s ms" % (a - T, b - T, b - a,
        "%+.0f" % (prev[-1]["t"] - T) if prev else "?", "%+.0f" % (nxt[0]["t"] - T) if nxt else "?"))
    if ph: print("GPU leaves the floor %.0f ms after the last PROCHOT# sample" % (b - T - max([p for p in ph if p <= b - T] or [ph[0]])))
    for name, lo, hi in (("before", T - 1000, a), ("floor", a, b + 1), ("after", b + 1, b + 2000)):
        w = [r for r in win if lo <= r["t"] < hi]
        print("  %-6s GPU %s MHz, CPU %s MHz, package %s W, platform %s W" % (name, med([r["g"] for r in w]), med([r["c"] for r in w]), med([num(r.get("pkg_w")) for r in w]), med([num(r.get("psys_w")) for r in w])))
    last = None
    for r in win:
        if r["L"] is None: continue
        cur = tuple(r.get(c) for c in ("pl4_w", "mmio_pl1_w", "mmio_pl2_w", "psys65C"))
        if last and cur != last: print("  limits %+5.0f ms (%+.0f from the end of the floor): PL4 %s, PL1 %s, PL2 %s W, PSys %s" % ((r["t"] - T, r["t"] - b) + cur))
        last = cur
p = os.path.join(d, "hwp.txt")
if os.path.exists(p):
    print("\nHWP requests (min/max/epp, changes only):"); last = None
    for blk in open(p).read().split("=== ")[1:]:
        ls = blk.splitlines(); cur = sorted(set("%s min=%s max=%s epp=%s" % (m.group(1).strip(), m.group(2), m.group(3), m.group(4)) for l in ls[1:] for m in [re.search(r"CPU\d+\[(\w+) .*?req\(min=(\d+),max=(\d+),des=\d+,epp=(0x\w+)", l)] if m))
        if cur != last: print("  %s  %s" % (ls[0], "; ".join(cur)))
        last = cur
