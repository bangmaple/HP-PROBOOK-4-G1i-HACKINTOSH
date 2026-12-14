"""Check every row of mlc.tsv points at an If opcode (0xA0) in dsdt.aml. Usage: mlc_verify.py aml tsv"""
import sys
aml = open(sys.argv[1], 'rb').read()
rows = [l.rstrip('\n').split('\t') for l in open(sys.argv[2])]
bad = [r for r in rows if aml[int(r[0], 16)] != 0xA0]
print(f'{len(rows)} module-level If rows, {len(bad)} not at an If opcode')
for r in bad[:10]:
    print(' bad', r)
