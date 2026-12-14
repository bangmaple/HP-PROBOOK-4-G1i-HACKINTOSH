import os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fwdscope as f

d, s = f.parse('dsdt.dsl')
print(len(d), 'defs', len(s), 'scopes')
for ln, full, raw in s:
    if ln in (52849, 63678, 47934, 57555, 52619, 14198, 62838):
        print(ln, raw, '.'.join(full), 'def at', d.get(full))
for k in [('_SB_', 'PC00', 'RP01', 'PXSX'), ('_SB_', 'PC02'), ('_SB_', 'PC00', 'XHCI')]:
    print(k, d.get(k))

src = '''DefinitionBlock ("", "DSDT", 2, "X", "Y", 1)
{
    Scope (_SB.FOO)
    {
        Name (A, 1)
    }
    Scope (_SB)
    {
        Device (FOO)
        {
        }
    }
}
'''
p = os.path.join(tempfile.gettempdir(), 'fwd_t.dsl')
open(p, 'w').write(src)
d2, s2 = f.parse(p)
fwd = [x for x in s2 if x[1] == ('_SB_', 'FOO_')]
assert fwd and d2.get(('_SB_', 'FOO_'), 0) > fwd[0][0], (s2, d2)
print('synthetic forward-ref detected OK:', fwd, d2.get(('_SB_', 'FOO_')))
