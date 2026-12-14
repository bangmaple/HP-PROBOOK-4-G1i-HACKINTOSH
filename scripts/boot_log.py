"""Filter `log show --style ndjson` lines of one boot. Usage: boot_log.py BOOTUUIDPREFIX REGEX [MAX] < file.ndjson"""
import sys, json, re
want, rx = sys.argv[1], re.compile(sys.argv[2], re.I); n = int(sys.argv[3]) if len(sys.argv) > 3 else 100
rows = []
for l in sys.stdin:
    try: d = json.loads(l)
    except Exception: continue
    if not d.get("bootUUID", "").startswith(want): continue
    m = d.get("eventMessage", ""); p = d.get("processImagePath", "").rsplit("/", 1)[-1]
    if rx.search(p + " " + m): rows.append((d.get("machTimestamp", 0), d["timestamp"][11:23], p, m.replace("\n", " | ")))
rows.sort()
for r in rows[:n]: print(r[1], r[2][:12], r[3][:250])
print("--", len(rows))
