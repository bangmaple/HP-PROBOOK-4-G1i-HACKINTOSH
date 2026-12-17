#!/usr/bin/env python3
"""Compare the acpiexec `namespace` dumps and `evaluate` results of two runs.
usage: compare_ns.py A.log B.log [--evals]
Prints objects only in A, only in B, objects whose type differs, and integer/string values
that differ (after init). Addresses and reference counts are ignored."""
import re, sys

NS = re.compile(r'^\s*(\d+)\s+(\S{1,4})\s+(\w+)\s+(?:0x)?[0-9a-fA-F]{6,16}\s+\d+\s?(.*)$')


def parse(path):
    lines = open(path, encoding='latin-1').read().splitlines()
    objs, stack = {}, []
    in_ns = False
    for ln in lines:
        m = NS.match(ln)
        if not m:
            if in_ns and ln.startswith('Evaluating'):
                break
            continue
        in_ns = True
        depth, name, typ, rest = int(m.group(1)), m.group(2), m.group(3), m.group(4)
        stack = stack[:depth] + [name]
        p = '\\' + '.'.join(stack)
        val = ''
        if typ in ('Integer', 'String'):
            val = re.sub(r'0x[0-9a-fA-F]{8,16}', '', rest).strip()
        elif typ == 'Method':
            mm = re.search(r'Args (\d)', rest)
            val = f'args {mm.group(1)}' if mm else ''
        objs[p] = (typ, val)
    evals = {}
    cur = None
    cmds = []
    m = re.search(r'-b (namespace;[^\n]*)', ' '.join(lines[:5]))
    for ln in lines:
        if ln.startswith('Evaluating '):
            cur = f'{len(evals):02d} ' + ln.split(' ', 1)[1].strip()
            evals[cur] = []
        elif cur is not None:
            if ln.startswith('Evaluating') or ln.startswith('- '):
                cur = None
                continue
            s = re.sub(r'0x[0-9a-fA-F]{9,16}', '', ln).strip()
            if s and not s.startswith('acpi_sem') and 'Outstanding allocations' not in s:
                evals[cur].append(s)
    return objs, evals


def main(a, b, show_evals):
    A, EA = parse(a)
    B, EB = parse(b)
    onlya = sorted(set(A) - set(B))
    onlyb = sorted(set(B) - set(A))
    typ = sorted(p for p in set(A) & set(B) if A[p][0] != B[p][0])
    val = sorted(p for p in set(A) & set(B) if A[p][0] == B[p][0] and A[p][1] != B[p][1])
    print(f'objects: A {len(A)}  B {len(B)}  only-A {len(onlya)}  only-B {len(onlyb)}  type-diff {len(typ)}  value-diff {len(val)}')
    for t, lst in (('only in A', onlya), ('only in B', onlyb)):
        for p in lst:
            print(f'  {t}: {p} [{(A if t == "only in A" else B)[p][0]}]')
    for p in typ:
        print(f'  type: {p}  A={A[p][0]}  B={B[p][0]}')
    for p in val:
        print(f'  value: {p}  A={A[p][1]!r}  B={B[p][1]!r}')
    if show_evals:
        for k in sorted(set(EA) | set(EB)):
            ra, rb = ' | '.join(EA.get(k, ['-'])), ' | '.join(EB.get(k, ['-']))
            flag = 'SAME' if ra == rb else 'DIFF'
            print(f'  eval {flag} {k}\n      A: {ra[:230]}\n      B: {rb[:230]}')


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2], '--evals' in sys.argv)
