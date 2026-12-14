"""List module-level If blocks (outside Methods) in a DSDT, with exact AML offsets, from the
mixed ASL/AML listing produced by `iasl -l -d dsdt.aml`.
macOS's ACPICA (20160930) defers module-level If bodies; objects inside them do not exist at
table-load time, so any load-time Scope() into them aborts the whole table.
Usage: python3 -I mlc_ifs.py listing.dsl  -> TSV: offset depth parent kind predicate
"""
import re, sys

OFF = re.compile(r'^\s+([0-9A-F]{4,8}): ((?:[0-9A-F]{2} )+)')
KW = re.compile(r'^(Scope|Device|Method|Processor|PowerResource|ThermalZone|If|ElseIf|Else|While|Switch|Case|Default|Field|IndexField|BankField|Package|Buffer|VarPackage)\b\s*\(?([^,)]*)')
CONTAINERS = ('Scope', 'Device', 'Processor', 'PowerResource', 'ThermalZone')


def scan(path):
    lines = open(path, encoding='latin-1').read().splitlines()
    stack, pending, out = [], None, []
    for k, ln in enumerate(lines):
        s = ln.strip()
        if not s or OFF.match(ln) or s.startswith(('//', '/*', '*')):
            continue
        m = KW.match(s)
        if m:
            kind, arg = m.group(1), m.group(2).strip()
            if kind in ('If', 'ElseIf') and not any(t == 'Method' for t, _ in stack):
                off = None
                for j in range(k + 1, min(k + 8, len(lines))):
                    mm = OFF.match(lines[j])
                    if mm:
                        b = [int(x, 16) for x in mm.group(2).split()]
                        off = int(mm.group(1), 16)
                        if kind == 'ElseIf':
                            off += 1 + (b[1] >> 6) + 1
                        pred = next((lines[t].strip() for t in range(j + 1, j + 5) if lines[t].strip() and not OFF.match(lines[t])), '')
                        break
                parent = next((a for t, a in reversed(stack) if t in CONTAINERS), '\\')
                tail = s.split('(', 1)[1] if '(' in s else ''
                out.append((off, len(stack), parent, kind, (tail + pred) if (not tail or s.endswith('(')) else tail, k + 1))
            name = arg.split('.')[-1].lstrip('\\^') if kind in CONTAINERS else ''
            pending = (kind, name)
        if s == '{':
            stack.append(pending or ('blk', ''))
            pending = None
        elif s.startswith('}'):
            if stack:
                stack.pop()
    return out


if __name__ == '__main__':
    for off, depth, parent, kind, pred, line in scan(sys.argv[1]):
        print(f'{off:#08x}\t{depth}\t{parent}\t{kind}\t{pred}\tL{line}')
