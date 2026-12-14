"""Find relative Scope(_SB.xxx) opcodes nested inside module-level If blocks. Usage: find_scope.py aml tsv"""
import sys, re
aml = open(sys.argv[1], 'rb').read()
blocks = []
for row in open(sys.argv[2], encoding='latin-1'):
    off, depth, parent, kind, pred, line = row.rstrip('\n').split('\t')
    o = int(off, 16); n = (aml[o + 1] >> 6) + 1
    L = aml[o + 1] & (0x3F if n == 1 else 0x0F)
    for k in range(1, n): L |= aml[o + 1 + k] << (4 + 8 * (k - 1))
    blocks.append((o, o + 1 + L, parent, pred, line))
for m in re.finditer(rb'\x10', aml):
    i = m.start(); n = (aml[i + 1] >> 6) + 1
    nm = aml[i + 1 + n:i + 1 + n + 9]
    if nm[:1] == b'\x2e' and nm[1:5] == b'_SB_':
        inside = [b for b in blocks if b[0] < i < b[1]]
        if inside:
            b = inside[-1]
            print(f'Scope@{i:#x} name={nm[1:9].decode("latin-1")} in If@{b[0]:#x} parent={b[2]} pred={b[3]} {b[4]} rel={i-b[0]:#x}')
