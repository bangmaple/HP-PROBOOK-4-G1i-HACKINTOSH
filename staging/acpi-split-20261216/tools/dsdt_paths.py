"""Map AML offsets of an `iasl -l -d` listing to the enclosing ASL block stack.
usage: python3 -I dsdt_paths.py listing.dsl HEXOFF [HEXOFF...]"""
import re, sys
HEX = re.compile(r'^ +([0-9A-F]{4,8}): ')
KW = re.compile(r'^(Scope|Device|Method|PowerResource|ThermalZone|Processor|If|Else|ElseIf|While)\s*\(?\s*([^,)]*)')
def scan(path, targets):
    targets = sorted(targets); res = {}; stack = []; pending = None
    for ln in open(path, encoding='latin-1'):
        m = HEX.match(ln)
        if m:
            off = int(m.group(1), 16)
            while targets and targets[0] <= off + 16:
                t = targets.pop(0); res[t] = [s for s in stack if s]
            continue
        s = ln.strip()
        if not s: continue
        k = KW.match(s)
        if k: pending = f'{k.group(1)}({k.group(2).strip()})' if k.group(1) not in ('Else',) else 'Else'
        if s == '{': stack.append(pending); pending = None
        elif s.startswith('}'):
            if stack: stack.pop()
    return res
r = scan(sys.argv[1], [int(x, 16) for x in sys.argv[2:]])
for t, st in sorted(r.items()):
    print(f'{t:#07x}: ' + ' > '.join(x for x in st if not x.startswith('Method') or True))
