"""Summarise macOS unified log CSV (from parse_unifiedlog.sh): boots, then errors/faults of the latest boot.
Usage: python3 -I analyze_log.py unifiedlog.csv [boot_index(-1)]"""
import csv, sys, collections, re
csv.field_size_limit(1 << 30)
path = sys.argv[1]; want = int(sys.argv[2]) if len(sys.argv) > 2 else -1
boots = collections.OrderedDict()
rows = []
with open(path, newline='', encoding='utf-8', errors='replace') as f:
    for r in csv.DictReader(f):
        b = r['Boot UUID']
        s = boots.setdefault(b, {'first': r['Timestamp'], 'last': r['Timestamp'], 'n': 0})
        s['n'] += 1; s['first'] = min(s['first'], r['Timestamp']); s['last'] = max(s['last'], r['Timestamp'])
        rows.append((b, r['Timestamp'], r['Log Type'], r['Process'], r['Subsystem'], r['Category'], r['Message']))
order = sorted(boots, key=lambda b: boots[b]['first'])
for i, b in enumerate(order):
    print(f'boot[{i}] {b} {boots[b]["first"]} .. {boots[b]["last"]} lines={boots[b]["n"]}')
B = order[want]
print(f'\n=== analysing boot {B}')
sel = [r for r in rows if r[0] == B]
lt = collections.Counter(r[2] for r in sel); print('log types:', dict(lt))
bad = [r for r in sel if r[2] in ('Error', 'Fault')]
by = collections.Counter(r[3] for r in bad)
print('\nError/Fault by process (top 25):')
for p, c in by.most_common(25): print(f'  {c:6d} {p}')
def norm(m): return re.sub(r'0x[0-9a-fA-F]+|\d+', '#', m)[:160]
for proc in [p for p, _ in by.most_common(12)]:
    msgs = collections.Counter(norm(r[6]) for r in bad if r[3] == proc)
    print(f'\n--- {proc}')
    for m, c in msgs.most_common(5): print(f'  {c:5d} {m}')
kern = [r for r in sel if r[3] in ('kernel', '/kernel')]
print(f'\n=== kernel lines {len(kern)}; notable:')
pat = re.compile(r'panic|fail|error|timeout|stall|not found|AE_|ACPI|IOGraphics|UEFIGraphicsFB|framebuffer|AppleRTC|RTC|Voodoo|AirportItlwm|itlwm|IntelBluetooth|NVMe|IONVMe|USBToolBox|Realtek|ECEnabler|SMCBattery|CpuTopology', re.I)
seen = collections.Counter()
for r in kern:
    if pat.search(r[6]):
        k = norm(r[6])
        seen[k] += 1
        if seen[k] == 1 and sum(1 for _ in seen) <= 150: print(f'  {r[1][11:23]} {r[6][:220]}')

