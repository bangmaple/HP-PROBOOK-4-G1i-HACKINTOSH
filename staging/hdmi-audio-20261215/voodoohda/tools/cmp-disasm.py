#!/usr/bin/env python3 -I
"""Function-level comparison of two x86_64 Mach-O kexts (read-only).
Normalises addresses/immediate pointers away; reports per-function: identical normalised listing,
identical mnemonic sequence, or a difflib similarity ratio. Usage: cmp-disasm.py A B [symbol-regex] [-v]"""
import subprocess, sys, re, difflib
def disasm(path):
    out = subprocess.run(["xcrun","objdump","-d","--no-show-raw-insn","--no-leading-addr",path],
                         capture_output=True, text=True).stdout
    funcs, cur = {}, None
    for line in out.split("\n"):
        m = re.match(r"^(_\S+):$", line) or re.match(r"^<(_\S+)>:$", line)
        if m: cur = m.group(1); funcs[cur] = []; continue
        if cur and line[:1] in (" ", "\t") and line.strip():
            l = re.sub(r"\s+##?.*$", "", line.strip())
            l = re.sub(r"0x[0-9a-f]+", "X", l); l = re.sub(r"<[^>]*>", "", l)
            l = re.sub(r"\s+", " ", l).strip()
            if l: funcs[cur].append(l)
    return funcs
a, b = disasm(sys.argv[1]), disasm(sys.argv[2])
pat = re.compile(sys.argv[3]) if len(sys.argv) > 3 and not sys.argv[3].startswith("-") else None
verbose = "-v" in sys.argv
ident = mnem = 0; rows = []
for n in sorted(set(a) & set(b)):
    if pat and not pat.search(n): continue
    x, y = a[n], b[n]
    if x == y: ident += 1; kind = "identical"
    elif [i.split(" ")[0] for i in x] == [i.split(" ")[0] for i in y]: mnem += 1; kind = "same-mnemonics"
    else: kind = "ratio %.3f" % difflib.SequenceMatcher(None, x, y, autojunk=False).ratio()
    rows.append((n, len(x), len(y), kind))
tot = len(rows)
print(f"functions compared {tot}: identical {ident}, same mnemonic sequence {mnem}, other {tot-ident-mnem}")
print(f"only in A {len(set(a)-set(b))}, only in B {len(set(b)-set(a))}")
for r in rows:
    if verbose or (pat and True) or not r[3].startswith(("identical","same")):
        print(f"  {r[0][:78]:78s} {r[1]:5d} {r[2]:5d}  {r[3]}")
