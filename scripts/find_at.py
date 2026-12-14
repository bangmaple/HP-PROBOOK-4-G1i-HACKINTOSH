"""Which module-level If block has a Scope opcode at relative offset REL (hex)? find_at.py aml tsv REL"""
import sys
aml = open(sys.argv[1], 'rb').read(); rel = int(sys.argv[3], 16)
for row in open(sys.argv[2], encoding='latin-1'):
    off, depth, parent, kind, pred, line = row.rstrip('\n').split('\t')
    o = int(off, 16)
    for base in (o, o - 0x10, o + 0x10):
        for d in range(-8, 9):
            i = base + rel + d
            if 0 <= i < len(aml) - 12 and aml[i] == 0x10:
                n = (aml[i + 1] >> 6) + 1
                nm = aml[i + 1 + n:i + 1 + n + 9]
                if nm[:1] == b'\x2e' and nm[1:5] == b'_SB_':
                    print(f'If@{o:#x} op@{aml[o]:#x} {pred} parent={parent} {line} scope@{i:#x} {nm[1:].decode("latin-1")} delta={i-o:#x}')
