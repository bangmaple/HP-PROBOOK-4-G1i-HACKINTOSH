"""Print kernel messages of a boot matching a regex, in time order. grep_kernel.py csv boot_uuid regex [max]"""
import csv, sys, re, os
csv.field_size_limit(1 << 30)
rx = re.compile(sys.argv[3], re.I); mx = int(sys.argv[4]) if len(sys.argv) > 4 else 80; out = []
with open(sys.argv[1], newline='', encoding='utf-8', errors='replace') as f:
    for r in csv.DictReader(f):
        if r['Boot UUID'] == sys.argv[2] and r['Process'].endswith(os.environ.get('PROC', 'kernel')) and rx.search(r['Message']):
            out.append((r['Timestamp'], r['Message'].replace('\n', ' | ')))
for t, m in sorted(out)[:mx]: print(t[11:23], m[:300])
print(f'-- {len(out)} matches')
