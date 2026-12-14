"""Find Scope() blocks in a disassembled DSDT whose target is not yet defined
(defined later in the same table, or only in another table) - i.e. forward
references that a one-pass ACPI loader (macOS AppleACPIPlatform) may reject.
Usage: python3 fwdscope.py dsdt.dsl [ssdt*.dsl ...]
"""
import re, sys

DEF = re.compile(r'^\s*(Device|Scope|Method|Processor|PowerResource|ThermalZone|Name|OperationRegion|Field|IndexField)\s*\(([^,)]+)')
OPEN_KW = re.compile(r'^\s*(Device|Scope|Processor|PowerResource|ThermalZone|Method|If|Else|ElseIf|While|Field|IndexField|BankField|Package|Buffer|Switch|Case|Default)\b')


def norm(seg):
    return seg.strip().strip('"').replace('_SB_', '_SB').rstrip('_') if False else seg.strip()


def pad(n):
    return (n + '____')[:4] if n not in ('\\',) else n


def resolve(cur, name):
    name = name.strip()
    if name.startswith('\\'):
        parts, base = name[1:], []
    else:
        base = list(cur)
        parts = name
        while parts.startswith('^'):
            base = base[:-1]
            parts = parts[1:]
    segs = [pad(s) for s in parts.split('.') if s]
    # single-segment relative names may resolve upward; multi-seg are relative to cur
    return tuple(base + segs)


def parse(path):
    lines = open(path, encoding='latin-1').read().splitlines()
    stack = []  # (kind, nspath)
    defs, scopes = {}, []
    pending = None
    for i, ln in enumerate(lines, 1):
        s = ln.strip()
        if s.startswith('//') or s.startswith('/*') or s.startswith('*'):
            continue
        cur = next((p for k, p in reversed(stack) if p is not None), ())
        m = DEF.match(ln)
        if m:
            kind, nm = m.group(1), m.group(2)
            if kind in ('Field', 'IndexField'):
                pending = ('Field', None)
            else:
                full = resolve(cur, nm)
                if kind == 'Scope':
                    scopes.append((i, full, nm.strip()))
                    pending = ('Scope', full)
                else:
                    defs.setdefault(full, i)
                    pending = (kind, full if kind in ('Device', 'Processor', 'PowerResource', 'ThermalZone', 'Method') else None)
                    if kind in ('Name', 'OperationRegion'):
                        pending = None
        elif OPEN_KW.match(ln):
            pending = ('blk', None)
        # field unit names inside Field blocks
        if stack and stack[-1][0] == 'Field':
            fm = re.match(r'^\s*([A-Z_][A-Z0-9_]{0,3}),\s*\d+', ln)
            if fm:
                defs.setdefault(resolve(cur, fm.group(1)), i)
        if s == '{':
            if pending:
                k, p = pending
                stack.append((k, p if k in ('Scope', 'Device', 'Processor', 'PowerResource', 'ThermalZone') else None))
                if k == 'Method':
                    stack[-1] = ('Method', None)
            else:
                stack.append(('blk', None))
            pending = None
        elif s.startswith('}'):
            if stack:
                stack.pop()
    return defs, scopes


def main():
    dsdt = sys.argv[1]
    defs, scopes = parse(dsdt)
    other = {}
    for f in sys.argv[2:]:
        d, _ = parse(f)
        for k, v in d.items():
            other.setdefault(k, f)
    issues = 0
    for line, full, raw in scopes:
        tgt = full
        if tgt in (('_SB_',), ('_GPE',), ('_PR_',), ('_TZ_',), ('_SI_',), ()):
            continue
        dl = defs.get(tgt)
        if dl is not None and dl < line:
            continue
        issues += 1
        where = f'defined later at line {dl}' if dl else (f'only in {other[tgt]}' if tgt in other else 'NOT FOUND in given tables')
        print(f'line {line}: Scope ({raw}) -> {".".join(tgt)}: {where}')
    print(f'-- {issues} forward/external Scope targets, {len(scopes)} scopes total')


if __name__ == '__main__':
    main()
