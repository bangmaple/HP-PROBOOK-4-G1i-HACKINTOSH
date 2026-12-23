"""analyze.py <capture dir>: one table per AC change, then what was slow. Reads files only."""
import csv, os, re, statistics as st, sys
D = sys.argv[1]
def num(v):
    try: return float(v)
    except (TypeError, ValueError): return None
rows = []
for r in csv.DictReader(open(os.path.join(D, "samples.csv"))):
    h = lambda k: int(r[k], 16) if (r.get(k) or "").startswith("0x") else None
    rows.append(dict(t=float(r["ms"]), clock=r["time"], late=float(r["late_ms"]), cpu=num(r["cpu_mhz"]), busy=num(r["cpu_busy_pct"]),
                     gpu=num(r["gt_act"]), ac=int(r["ac_notifies"]), lim=h("lim64F"), gt=h("gt0_limits"), pl1=num(r["mmio_pl1_w"]), pl2=num(r["mmio_pl2_w"])))
events = []
for a, b in zip(rows, rows[1:]):
    if a["ac"] >= 0 and b["ac"] > a["ac"] and (not events or b["t"] - events[-1]["t"] > 3000): events.append(b)
if not events: print("No AC change was recorded, so there is nothing to compare."); sys.exit(0)
med = lambda x: st.median(x) if x else None
fmt = lambda v: "-" if v is None else "%.0f" % v
share = lambda w, key, bit: (lambda x: sum(1 for v in x if v & bit) / len(x) if x else 0.0)([r[key] for r in w if r[key] is not None])
low = lambda w: (lambda x: sum(1 for v in x if v <= 300) / len(x) if x else 0.0)([r["gpu"] for r in w if r["gpu"]])  # 0 = GPU asleep, ignored
def win(t, a, b): return [r for r in rows if t + a <= r["t"] < t + b]
for n, e in enumerate(events, 1):
    t = e["t"]; base = win(t, -5000, -1000)
    print("\n== AC change %d, notify at %s ==" % (n, e["clock"]))
    print("%12s %8s %8s %9s %9s %8s %8s %12s %8s %7s" % ("ms", "CPU MHz", "GPU MHz", "GPU<=300", "PROCHOT", "PL4/EDP", "PL1/PL2", "limits W", "late ms", "busy %"))
    for a, b in [(-5000, -1000)] + [(x, x + 500) for x in range(-1000, 6000, 500)]:
        w = win(t, a, b)
        if not w: continue
        p = [(r["pl1"], r["pl2"]) for r in w if r["pl1"] is not None]
        print("%12s %8s %8s %8.0f%% %8.0f%% %7.0f%% %7.0f%% %12s %8.0f %7s" % ("%d..%d" % (a, b), fmt(med([r["cpu"] for r in w])),
              fmt(med([r["gpu"] for r in w if r["gpu"]])), 100 * low(w), 100 * share(w, "gt", 1), 100 * share(w, "gt", 0x100),
              100 * share(w, "lim", 0xC00), "%.0f/%.0f" % min(p) if p else "-", max(r["late"] for r in w), fmt(med([r["busy"] for r in w if r["busy"] is not None and r["busy"] >= 0]))))
    if len(base) < 20: print("  Less than about 1 s of data before this change: no verdict."); continue
    w = win(t, -1000, 3000); found = []
    if low(w) > 0.25 and low(w) > low(base) + 0.2: found.append("A GPU CLAMP: the GPU ran at or below 300 MHz in %.0f%% of awake samples (%.0f%% before)" % (100 * low(w), 100 * low(base)))
    cb, cw = med([r["cpu"] for r in base]), med([r["cpu"] for r in win(t, 0, 2500)])
    if cb and cw and cw < 0.6 * cb: found.append("B CPU CLOCK: median %.0f MHz, %.0f MHz before" % (cw, cb))
    if share(w, "lim", 0xC00) > share(base, "lim", 0xC00) + 0.2: found.append("C PL1/PL2: the power limits were the active limiter")
    s = max(r["late"] for r in w)
    if s > 40 and s > 2 * max(r["late"] for r in base): found.append("D STALL: the sampler woke up %.0f ms late" % s)
    bb, bw = (med([r["busy"] for r in x if r["busy"] is not None and r["busy"] >= 0]) or 0 for x in (base, win(t, 0, 3000)))
    if bw > bb + 25: found.append("E BUSY: CPU use %.0f%%, %.0f%% before (see the process list)" % (bw, bb))
    print("RESULT: " + ("\n        ".join(found) if found else "nothing crossed a threshold; compare the rows by hand"))
# processes that used the most CPU between consecutive ps snapshots (about 1 s apart)
snaps = []
for line in open(os.path.join(D, "ps.txt"), errors="replace"):
    if line.startswith("==="): snaps.append((line[4:].strip(), {})); continue
    m = re.match(r"\s*(\d+)\s+(?:(\d+):)?(\d+):(\d+\.\d+)\s+(.*)", line)
    if m and snaps: snaps[-1][1][(m[1], m[5])] = int(m[2] or 0) * 3600 + int(m[3]) * 60 + float(m[4])
sec = lambda c: int(c[:2]) * 3600 + int(c[3:5]) * 60 + float(c[6:])
for n, e in enumerate(events, 1):
    s = [x for x in snaps if -1.5 <= sec(x[0]) - sec(e["clock"]) <= 4]
    if len(s) > 1:
        d = sorted(((v - s[0][1].get(k, v), k[1]) for k, v in s[-1][1].items()), reverse=True)[:6]
        print("\nChange %d, CPU seconds per process %s-%s: %s" % (n, s[0][0], s[-1][0], ", ".join("%s %.2f" % (k, v) for v, k in d)))
